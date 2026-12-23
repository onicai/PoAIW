"""Test that a reward or a team payout that fails is kept, can be sent or closed later, and is never paid twice

`make test-payments` runs it after test_payment_once.py, `make test-payments PAYMENT_TESTS=test_payouts.py` alone.
It needs in $WASM_DIR what test_payment_once.py needs, and ledger_proxy_stub.wasm: LedgerProxyStub.mo
"""

import re
from concurrent.futures import ThreadPoolExecutor
from types import SimpleNamespace

import pytest
from test_payment_once import CREATE, TOP_UP, new_game_state, pay, redeem, redemption, set_buffer
from test_payments import (
    ADMIN,
    BUYER,
    ICP,
    ICP_LEDGER,
    SELLER,
    STRANGER,
    account,
    balance,
    call,
    create_canister,
    funnai_ledger,
    icp,
    install,
    mainer_fields,
    manage,
    ok,
    ok_nat,
    refused,
    transfer,
    upgrade,
    wait_until,
)

OWNERS = (BUYER, SELLER, STRANGER)  # first, second and third place
PARTICIPATION = 8_185_647_290 // 3
REWARDS = [6_366_614_570 + PARTICIPATION, 2_728_549_100 + PARTICIPATION, 909_516_367 + PARTICIPATION]

CHALLENGE = (
    'challengeTopic = "t"; challengeTopicId = "t"; challengeTopicCreationTimestamp = 0 : nat64; challengeTopicStatus = variant { Open }; '
    "cyclesGenerateChallengeGsChctrl = 0 : nat; cyclesGenerateChallengeChctrlChllm = 0 : nat; "
    'challengeQuestion = "q"; challengeQuestionSeed = 0 : nat32; mainerPromptId = "p"; mainerMaxContinueLoopCount = 0 : nat; '
    'mainerNumTokens = 0 : nat64; mainerTemp = 0.0 : float64; judgePromptId = "p"; '
)
CYCLES_FIELDS = [
    "cyclesSubmitResponse",
    "protocolOperationFeesCut",
    "cyclesGenerateResponseSactrlSsctrl",
    "cyclesGenerateResponseSsctrlGs",
    "cyclesGenerateResponseSsctrlSsllm",
    "cyclesGenerateResponseOwnctrlGs",
    "cyclesGenerateResponseOwnctrlOwnllmLOW",
    "cyclesGenerateResponseOwnctrlOwnllmMEDIUM",
    "cyclesGenerateResponseOwnctrlOwnllmHIGH",
    "cyclesGenerateScoreGsJuctrl",
    "cyclesGenerateScoreJuctrlJullm",
]


@pytest.fixture(scope="module")
def net() -> SimpleNamespace:
    """A GameState that closes a challenge after three scores. The admin is the Challenger and the Judge."""
    n = new_game_state("20t")
    n.ids = {name: icp("identity", "principal", "--identity", name) for name in (ADMIN, *OWNERS)}
    for role in ("Challenger", "Judge"):
        ok(call(n.game_state, "addOfficialCanister", f'(record {{ address = "{n.ids[ADMIN]}"; subnet = ""; canisterType = variant {{ {role} }} }})'))
    # Only the principal of a mAIner matters here, so those of the second and third place are not canisters
    n.addresses = [n.mainer, n.ids[SELLER], n.ids[STRANGER]]
    for i in (1, 2):
        ok(call(n.game_state, "addMainerAgentCanister", f"(record {{ {mainer_fields(n.addresses[i], n.ids[OWNERS[i]], i + 1)} }})"))
    ok(
        call(
            n.game_state,
            "setGameStateThresholdsAdmin",
            "(record { thresholdArchiveClosedChallenges = 140 : nat; thresholdMaxOpenChallenges = 7 : nat; "
            "thresholdMaxOpenSubmissions = 140 : nat; thresholdScoredResponsesPerChallenge = 3 : nat })",
        )
    )
    n.ledger = funnai_ledger(n.game_state, [n.ids[ADMIN]])
    return n


def close_challenge(net: SimpleNamespace) -> None:
    challenge = re.search(r'challengeId = "(\d+)"', ok(call(net.game_state, "addChallenge", f"(record {{ {CHALLENGE} }})"))).group(1)
    cycles = "".join(f"{field} = 0 : nat; " for field in CYCLES_FIELDS)
    for place, address in enumerate(net.addresses):
        ok(
            call(
                net.game_state,
                "addScoredResponse",
                f'(record {{ {CHALLENGE} {cycles} challengeId = "{challenge}"; challengeCreationTimestamp = 0 : nat64; challengeCreatedBy = ""; '
                f"challengeStatus = variant {{ Open }}; challengeClosedTimestamp = null; "
                f'challengeQueuedId = ""; challengeQueuedBy = principal "{address}"; challengeQueuedTo = principal "{address}"; challengeQueuedTimestamp = 0 : nat64; '
                f'challengeAnswer = "a"; challengeAnswerSeed = 0 : nat32; submittedBy = principal "{address}"; '
                f'submissionId = "{challenge}-{place}"; submittedTimestamp = 0 : nat64; submissionStatus = variant {{ Judging }}; '
                f'judgedBy = principal "{net.ids[ADMIN]}"; score = {5 - place} : nat; scoreSeed = 0 : nat32 }})',
            )
        )


def funnai(net: SimpleNamespace) -> list[int]:
    return [balance(net.ids[owner], net.ledger) for owner in OWNERS]


def paid(net: SimpleNamespace, before: list[int]) -> list[int]:
    return [now - then for now, then in zip(funnai(net), before)]


def unpaid(net: SimpleNamespace) -> SimpleNamespace:
    """The rewards that wait, once no answer of the ledger is expected any more"""
    answers = []

    def settled() -> bool:
        answers.append(call(net.game_state, "getUnpaidRewardsAdmin", query=True))
        assert "Ok = record" in answers[-1], answers[-1]  # not ok(): lastError can contain "Err"
        return "No answer from the ledger yet" not in answers[-1] and 'lastError = ""' not in answers[-1]

    wait_until(settled)
    answer = answers[-1]
    ids = [int(i) for i in re.findall(r"\bid = (\d+)", answer)]
    assert len(ids) == int(re.search(r"total = (\d+)", answer).group(1))
    return SimpleNamespace(ids=ids, unknown=answer.count("sentAt = opt"), answer=answer)


def send_unpaid(net: SimpleNamespace) -> int:
    return ok_nat(call(net.game_state, "sendUnpaidRewardsAdmin"))


def resolve(net: SimpleNamespace, ids: list[int], is_paid: bool) -> str:
    listed = "; ".join(f"{i} : nat" for i in ids)
    return call(net.game_state, "resolveUnpaidRewardsAdmin", f'(record {{ ids = vec {{ {listed} }}; isPaid = {str(is_paid).lower()}; note = "checked" }})')


def closed_payouts(net: SimpleNamespace) -> str:
    answer = call(net.game_state, "getClosedPayoutsAdmin", query=True)
    assert "Ok = vec" in answer, answer  # not ok(): lastError can contain "Err"
    return answer


# Rewards


def test__rewards_are_paid(net: SimpleNamespace) -> None:
    before = funnai(net)
    close_challenge(net)
    wait_until(lambda: paid(net, before) == REWARDS)
    assert unpaid(net).ids == []
    assert send_unpaid(net) == 0


def test__a_ledger_that_is_stopped(net: SimpleNamespace) -> None:
    """The rewards survive an upgrade and are paid once, also when several calls send them"""
    before = funnai(net)
    manage("stop", net.ledger)
    try:
        close_challenge(net)
        waiting = unpaid(net)
        assert len(waiting.ids) == waiting.unknown == 3
        for amount in REWARDS:
            assert f"amount = {amount} " in waiting.answer
        # An admin can't declare them unpaid while the ledger still recognises the same transfer
        refused(resolve(net, waiting.ids, False), "can still be sent safely")
        upgrade(net)
        assert unpaid(net).answer == waiting.answer
        assert send_unpaid(net) == 3
        assert unpaid(net).ids == waiting.ids
    finally:
        manage("start", net.ledger)
    with ThreadPoolExecutor(4) as pool:
        list(pool.map(lambda _: send_unpaid(net), range(4)))
    assert unpaid(net).ids == []
    assert paid(net, before) == REWARDS


def test__the_next_challenge_sends_them(net: SimpleNamespace) -> None:
    before = funnai(net)
    manage("stop", net.ledger)
    try:
        close_challenge(net)
        assert len(unpaid(net).ids) == 3
    finally:
        manage("start", net.ledger)
    close_challenge(net)
    wait_until(lambda: paid(net, before) == [2 * r for r in REWARDS])
    assert unpaid(net).ids == []


def test__a_lost_answer(net: SimpleNamespace) -> None:
    """The ledger paid, but GameState never heard. Sending again pays nothing more."""
    proxy = create_canister("3t")
    install(proxy, "ledger_proxy_stub.wasm", "--mode", "install")
    n = SimpleNamespace(**vars(net))
    n.ledger = funnai_ledger(net.game_state, [net.ids[ADMIN]], minter=proxy)
    call(proxy, "setLedger", f'("{n.ledger}")')
    ok(call(net.game_state, "setTokenLedgerCanisterId", f'("{proxy}")'))
    try:
        call(proxy, "loseAnswers", "(true)")
        close_challenge(n)
        waiting = unpaid(n)
        assert len(waiting.ids) == waiting.unknown == 3
        assert funnai(n) == REWARDS
        assert send_unpaid(n) == 3
        assert unpaid(n).ids == waiting.ids
        call(proxy, "loseAnswers", "(false)")
        assert send_unpaid(n) == 3
        assert unpaid(n).ids == []
        assert "Duplicate" in call(proxy, "getLastAnswer", query=True)
        assert funnai(n) == REWARDS
    finally:
        ok(call(net.game_state, "setTokenLedgerCanisterId", f'("{net.ledger}")'))


def test__a_refused_reward(net: SimpleNamespace) -> None:
    """It was certainly not paid. An admin closes the one that was paid by hand, and the others are sent."""
    before = funnai(net)
    ok(call(net.game_state, "setTokenLedgerCanisterId", f'("{ICP_LEDGER}")'))  # GameState has no ICP to send
    try:
        close_challenge(net)
        waiting = unpaid(net)
    finally:
        ok(call(net.game_state, "setTokenLedgerCanisterId", f'("{net.ledger}")'))
    assert (len(waiting.ids), waiting.unknown) == (3, 0) and "InsufficientFunds" in waiting.answer

    refused(resolve(net, [waiting.ids[0], 999_999], True), "There is no unpaid reward 999999")
    assert unpaid(net).ids == waiting.ids
    ok(resolve(net, waiting.ids[:1], True))
    refused(resolve(net, waiting.ids[:1], True), "There is no unpaid reward")
    ok(resolve(net, waiting.ids[1:], False))
    upgrade(net)
    closed = closed_payouts(net)
    assert closed.count("Reward = record") == 1 and f" id = {waiting.ids[0]} " in closed and 'note = "checked"' in closed

    assert send_unpaid(net) == 2
    assert unpaid(net).ids == []
    assert paid(net, before) == [0, *REWARDS[1:]]


# The team's share of a payment


def failed_payouts(net: SimpleNamespace) -> list[tuple[int, int, str]]:
    answer = call(net.game_state, "getFailedTeamPayoutsAdmin", query=True)
    assert "Ok = vec" in answer, answer
    return list(zip(*(map(int, re.findall(rf"{f} = (\d+)", answer)) for f in ("paymentTransactionBlockId", "amountE8s")), re.findall(r'reason = "([^"]*)', answer)))


def close_payout(net: SimpleNamespace, block: int, identity: str = ADMIN) -> str:
    return call(net.game_state, "closeFailedTeamPayoutAdmin", f'(record {{ paymentTransactionBlockId = {block} : nat64; note = "sent by hand" }})', identity)


def test__a_failed_team_payout(net: SimpleNamespace) -> None:
    """A refused payout and one above the cap stay in a list until an admin closes them. A paid one leaves it."""
    n = new_game_state("20t", net.mainer)
    set_buffer(n, 0)
    ok(call(n.game_state, "setTreasuryCanisterId", f'("{create_canister("1t")}")'))
    assert "true" in ok(call(n.game_state, "toggleDisburseFundsToTreasuryFlagAdmin"))
    assert "true" in ok(call(n.game_state, "toggleDisburseFundsToTeamFlagAdmin"))

    # Without ICP of its own, GameState can't pay the ledger fees of both shares
    refused_block = pay(n, ICP // 10)
    assert len(redeem(n, [redemption(n, TOP_UP, refused_block)]).ok) == 1
    wait_until(lambda: [p for p in failed_payouts(n) if p[2].startswith("Not sent")] != [])
    ((block, amount, reason),) = failed_payouts(n)
    assert (block, amount) == (refused_block, ICP * 9 // 100) and "InsufficientFunds" in reason

    transfer(account(n.game_state), ICP, ADMIN)
    before = balance(n.game_state)
    assert len(redeem(n, [redemption(n, TOP_UP, pay(n, ICP // 10))]).ok) == 1
    wait_until(lambda: balance(n.game_state) < before)
    wait_until(lambda: len(failed_payouts(n)) == 1)

    # A creation, because GameState has too few cycles for a top-up of this size
    big_block = pay(n, 112 * ICP)
    assert len(redeem(n, [redemption(n, CREATE, big_block)]).ok) == 1
    wait_until(lambda: len(failed_payouts(n)) == 2)
    wait_until(lambda: "above the cap" in failed_payouts(n)[1][2])
    assert failed_payouts(n)[1][:2] == (big_block, 112 * ICP * 9 // 10)

    before_upgrade = failed_payouts(n)
    upgrade(n)
    assert failed_payouts(n) == before_upgrade
    refused(close_payout(n, refused_block, STRANGER), "Unauthorized")
    ok(close_payout(n, refused_block))
    refused(close_payout(n, refused_block), "InvalidId")
    assert [p[0] for p in failed_payouts(n)] == [big_block]
    closed = closed_payouts(n)
    assert "TeamPayout = record" in closed and str(refused_block) in closed and "sent by hand" in closed
