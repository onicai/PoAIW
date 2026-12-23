"""Test that GameState redeems a payment once and pays its shares out, also when calls run at the same time

`make test-payments` runs it after test_payments.py, `make test-payments PAYMENT_TESTS=test_payment_once.py` alone.
It needs in $WASM_DIR: game_state_canister.wasm and .did, mainer_canister.wasm and icrc1_ledger.wasm.gz.
With `pytest -s` it prints one line per case, with the cycles measured from the canister balances.
"""

import asyncio
import json
import re
import time
import uuid
from collections.abc import Iterator
from types import SimpleNamespace

import pytest
from icp_agent import Agent, Client
from icp_canister import Canister
from icp_identity import Identity
from test_payments import (
    ADMIN,
    BUYER,
    CONFIG,
    ICP,
    ICP_LEDGER,
    WASM_DIR,
    account,
    balance,
    bound_memo,
    call,
    create_canister,
    funnai_ledger,
    icp,
    install,
    mainer_fields,
    manage,
    next_block,
    ok,
    refused,
    set_minimum_top_up,
    timestamps,
    transfer,
    wait_until,
)

TOP_UP, TOP_UP_ANY, CREATE = "topUpCyclesForMainerAgent", "topUpCyclesForAnyMainerAgent", "createUserMainerAgent"
TOP_UP_FUNNAI, CREATE_WHITELISTED = "topUpCyclesForMainerAgentWithFunnai", "whitelistCreateUserMainerAgent"
ALREADY_REDEEMED = "Already redeem"
MAINER_CONFIG = {"mainerAgentCanisterType": {"ShareAgent": None}, "selectedLLM": [], "cyclesForMainer": 0, "subnetCtrl": "", "subnetLlm": ""}
TEAM_WALLET = "5d9bb4f164022de0933d3b45eaf33f1902e9578a2f330a1301d531c42bebf783"
OWN_CYCLES, MINTED_CYCLES = 0, 10_000  # buffers in trillion cycles: the balance of GameState is above or below it

Request = tuple[str, dict]


def cycles(canister: str) -> int:
    status = json.loads(manage("status", canister, "--json"))
    return int(str(status["cycles"]).replace("_", ""))


def new_game_state(cycles_: str, mainer: str = "") -> SimpleNamespace:
    """A GameState with one mAIner of the buyer, and as on prd a bonus of 20%"""
    n = SimpleNamespace(buyer=icp("identity", "principal", "--identity", BUYER), game_state=create_canister(cycles_), mainer=mainer)
    install(n.game_state, "game_state_canister.wasm", "--mode", "install")
    if not mainer:
        n.mainer = create_canister("3t")
        install(n.mainer, "mainer_canister.wasm", "--mode", "install")
        ok(call(n.mainer, "setGameStateCanisterId", f'("{n.game_state}")'))
    # Only a registered mAInerCreator may add a mAIner that a user owns
    admin = icp("identity", "principal", "--identity", ADMIN)
    ok(call(n.game_state, "addOfficialCanister", f'(record {{ address = "{admin}"; subnet = ""; canisterType = variant {{ MainerCreator }} }})'))
    ok(call(n.game_state, "addMainerAgentCanister", f"(record {{ {mainer_fields(n.mainer, n.buyer, 1)} }})"))

    ok(call(n.game_state, "setBonusCyclesTopupInPercent", "(20 : nat)"))
    ok(call(n.game_state, "setIcpForShareAgentAdmin", "(1 : nat64)"))
    ok(call(n.game_state, "setIcpForWhitelistShareAgentAdmin", "(1 : nat64)"))
    ok(call(n.game_state, "setLimitForCreatingMainerAdmin", "(record { mainerType = variant { ShareAgent }; newLimit = 100 : nat })"))
    ok(call(n.game_state, "togglePauseWhitelistMainerCreationFlagAdmin"))
    ok(call(n.game_state, "togglePauseProtocolFlagAdmin"))
    assert "flag = false" in call(n.game_state, "getPauseProtocolFlag", query=True)

    url = json.loads(icp("network", "status", "local", "--json"))["api_url"].rstrip("/")
    buyer = Identity.from_pem(icp("identity", "export", BUYER))
    assert str(buyer.sender()) == n.buyer
    # The nonce makes calls with the same argument different calls
    agent = Agent(buyer, Client(url), nonce_factory=lambda: uuid.uuid4().bytes)
    n.actor = Canister(agent, n.game_state, (WASM_DIR / "game_state_canister.did").read_text())
    return n


def set_buffer(net: SimpleNamespace, trillion_cycles: int) -> None:
    ok(call(net.game_state, "setProtocolCyclesBalanceBuffer", f"({trillion_cycles} : nat)"))


@pytest.fixture(scope="module")
def net() -> SimpleNamespace:
    n = new_game_state("60t")
    transfer(account(n.game_state), 10 * ICP, ADMIN)  # the protocol's own ICP
    return n


def pay(net: SimpleNamespace, amount: int) -> int:
    """The buyer pays. The memo names the mAIner, which only topUpCyclesForAnyMainerAgent needs."""
    return transfer(account(net.game_state), amount, BUYER, memo=bound_memo(net.mainer))


def entry(net: SimpleNamespace, address: str, timestamp: int, status: str) -> dict:
    return {
        "address": address,
        "subnet": "",
        "canisterType": {"MainerAgent": {"ShareAgent": None}},
        "creationTimestamp": timestamp,
        "createdBy": net.buyer,
        "ownedBy": net.buyer,
        "status": {status: None},
        "mainerConfig": MAINER_CONFIG,
    }


def redemption(net: SimpleNamespace, method: str, block: int, unlocked: int = 0) -> Request:
    payment = {"paymentTransactionBlockId": block}
    if method == TOP_UP_ANY:
        return method, payment | {"mainerAgentAddress": net.mainer}
    if method == CREATE:
        return method, payment | {"owner": [], "mainerConfig": MAINER_CONFIG}
    if method == CREATE_WHITELISTED:
        return method, payment | {"owner": []} | entry(net, "", unlocked, "Unlocked")
    return method, payment | {"mainerAgent": entry(net, net.mainer, 1, "Running")}


def redeem(net: SimpleNamespace, requests: list[Request], spacing: float = 0) -> SimpleNamespace:
    """Send each request `spacing` seconds after the previous one, without waiting for an answer"""
    sent, answered = [], []

    async def one(i: int, method: str, argument: dict) -> dict:
        await asyncio.sleep(i * spacing)
        sent.append(time.monotonic())
        # The certificate of a local network is not signed with the root key of mainnet
        (answer,) = await getattr(net.actor, f"{method}_async")(argument, verify_certificate=False)
        answered.append(time.monotonic())
        return answer.get("value", answer)

    async def all_calls() -> list:
        return await asyncio.gather(*(one(i, *r) for i, r in enumerate(requests)), return_exceptions=True)

    game_state, mainer, icp_before = cycles(net.game_state), cycles(net.mainer), balance(net.game_state)
    answers = asyncio.run(all_calls())
    result = SimpleNamespace(
        ok=[a["Ok"] for a in answers if isinstance(a, dict) and "Ok" in a],
        err=[a["Err"] for a in answers if isinstance(a, dict) and "Err" in a],
        failed=[repr(a) for a in answers if not isinstance(a, dict)],
        received=cycles(net.mainer) - mainer,
        lost=game_state - cycles(net.game_state),
        icp_spent=icp_before - balance(net.game_state),
    )
    times = [round(t - min(sent), 2) for t in (max(sent), min(answered, default=min(sent)), max(answered, default=min(sent)))]
    print(
        f"\nCASE {sorted({m for m, _ in requests})} calls={len(requests)} spacing={spacing} ok={len(result.ok)} err={len(result.err)} "
        f"failed={len(result.failed)} mainer_received={result.received:,} game_state_lost={result.lost:,} icp_spent={result.icp_spent:,} "
        f"last_sent/first_answer/last_answer={times}s"
    )
    print("  errors:", sorted({str(e) for e in result.err + result.failed}))
    return result


def assert_one_ok(result: SimpleNamespace, calls: int) -> None:
    assert not result.failed
    assert (len(result.ok), len(result.err)) == (1, calls - 1)


def assert_redeemed(net: SimpleNamespace, *requests: Request) -> None:
    for r in requests:
        result = redeem(net, [r])
        assert ALREADY_REDEEMED in str(result.err) and not result.icp_spent, result


def paid_entries(net: SimpleNamespace) -> int:
    return call(net.game_state, "getMainerAgentCanistersForUser", identity=BUYER, query=True).count("Paid")


@pytest.fixture(scope="module", params=[OWN_CYCLES, MINTED_CYCLES], ids=["own_cycles", "minted_cycles"])
def once(net: SimpleNamespace, request: pytest.FixtureRequest) -> Iterator[SimpleNamespace]:
    """What one call moves for a payment of 0.1 ICP. GameState sends cycles that it has, or converts the ICP first."""
    set_buffer(net, request.param)
    r = redemption(net, TOP_UP, pay(net, ICP // 10))
    first = redeem(net, [r])
    assert_one_ok(first, 1)
    assert first.received > 0
    assert (first.icp_spent > 0) == (request.param == MINTED_CYCLES)
    assert_redeemed(net, r)
    yield first
    set_buffer(net, OWN_CYCLES)


@pytest.mark.parametrize(("method", "calls"), [(TOP_UP, 10), (TOP_UP, 50), (TOP_UP_ANY, 10)])
def test__top_ups_at_the_same_time(net: SimpleNamespace, once: SimpleNamespace, method: str, calls: int) -> None:
    assert cycles(net.game_state) > 2 * calls * once.received, "GameState needs more cycles for this case"
    r = redemption(net, method, pay(net, ICP // 10))
    result = redeem(net, [r] * calls)
    assert_one_ok(result, calls)
    assert 0.5 * once.received < result.received < 1.5 * once.received and result.lost < 1.5 * once.received
    assert result.icp_spent == once.icp_spent
    assert_redeemed(net, r)


@pytest.mark.parametrize("spacing", [0, 0.2])
def test__creations_at_the_same_time(net: SimpleNamespace, once: SimpleNamespace, spacing: float) -> None:
    """GameState keeps one entry per timestamp, so calls that start in the same block share an entry"""
    before = paid_entries(net)
    r = redemption(net, CREATE, pay(net, ICP))
    assert_one_ok(redeem(net, [r] * 10, spacing), 10)
    assert paid_entries(net) - before == 1
    assert_redeemed(net, r)


def test__a_top_up_and_a_creation_with_one_payment(net: SimpleNamespace, once: SimpleNamespace) -> None:
    before, block = paid_entries(net), pay(net, ICP)
    requests = [redemption(net, method, block) for method in (TOP_UP, CREATE, TOP_UP_ANY)]
    result = redeem(net, requests * 4)
    assert_one_ok(result, 12)
    assert (paid_entries(net) - before) + (result.received > once.received) == 1
    assert_redeemed(net, *requests)


def test__two_unlocked_mainers_with_one_payment(net: SimpleNamespace, once: SimpleNamespace) -> None:
    unlock = f'(record {{ paymentTransactionBlockId = 0 : nat64; owner = opt principal "{net.buyer}"; mainerConfig = {CONFIG} }})'
    unlocked = [timestamps(ok(call(net.game_state, "unlockUserMainerAgent", unlock)))[0] for _ in range(2)]
    before, block = paid_entries(net), pay(net, ICP)
    requests = [redemption(net, CREATE_WHITELISTED, block, timestamp) for timestamp in unlocked]
    assert_one_ok(redeem(net, requests), 2)
    assert paid_entries(net) - before == 1
    assert_redeemed(net, redemption(net, TOP_UP, block))


@pytest.mark.parametrize("method", [TOP_UP, TOP_UP_ANY])
def test__a_failed_delivery(net: SimpleNamespace, once: SimpleNamespace, method: str) -> None:
    """The payment was used, so only an admin can make it redeemable again, and completes the top-up"""
    block = pay(net, ICP // 10)
    r = redemption(net, method, block)
    manage("stop", net.mainer)
    try:
        assert len(redeem(net, [r]).err) == 1
        assert_redeemed(net, r)
    finally:
        manage("start", net.mainer)
    assert_redeemed(net, r)

    def complete() -> str:
        fields = mainer_fields(net.mainer, net.buyer, 1)
        return call(net.game_state, "completeTopUpCyclesForMainerAgentAdmin", f"(record {{ paymentTransactionBlockId = {block} : nat64; mainerAgent = record {{ {fields} }} }})")

    argument = f"(record {{ paymentTransactionBlockId = {block} : nat64 }})"
    refused(complete(), ALREADY_REDEEMED)
    assert str(block) in ok(call(net.game_state, "getRedeemedTransactionBlockAdmin", argument))
    ok(call(net.game_state, "removeRedeemedTransactionBlockAdmin", argument))
    before = cycles(net.mainer)
    ok(complete())
    assert cycles(net.mainer) - before > 0.5 * once.received
    assert_redeemed(net, r)


def test__a_small_top_up_of_a_mainer_that_does_not_answer(net: SimpleNamespace) -> None:
    """It gets what was paid for, not the 100 B cycles that wake a frozen mAIner"""
    set_buffer(net, OWN_CYCLES)
    set_minimum_top_up(net, ICP // 100)
    manage("stop", net.mainer)
    try:
        result = redeem(net, [redemption(net, TOP_UP, pay(net, ICP // 100))])
    finally:
        manage("start", net.mainer)
        set_minimum_top_up(net, ICP // 10)
    assert_one_ok(result, 1)
    assert 0 < result.received < 60_000_000_000


def test__a_refused_transfer(net: SimpleNamespace) -> None:
    """Nothing moved, so the player can use the payment again without an admin"""
    n = new_game_state("10t", net.mainer)
    set_buffer(n, MINTED_CYCLES)
    set_minimum_top_up(n, 0)
    r = redemption(n, TOP_UP, pay(n, 30_000))  # GameState keeps 10%, which is less than the ledger fee to convert the rest
    result = redeem(n, [r])
    assert "InsufficientFunds" in str(result.err), result
    transfer(account(n.game_state), ICP, ADMIN)
    assert_one_ok(redeem(n, [r]), 1)
    assert_redeemed(n, r)


def test__funnai_top_ups(net: SimpleNamespace) -> None:
    """A failed delivery gives the cycles back and moves nothing else, so the player can use the payment again"""
    ledger = funnai_ledger(net.game_state, [net.buyer])

    def burn() -> Request:
        return redemption(net, TOP_UP_FUNNAI, transfer(account(net.game_state), 5 * ICP, BUYER, ledger=ledger))

    r = burn()
    manage("stop", net.mainer)
    try:
        assert len(redeem(net, [r]).err) == 1
    finally:
        manage("start", net.mainer)
    first = redeem(net, [r])
    assert_one_ok(first, 1)
    assert first.received > 0
    assert_redeemed(net, r)

    r = burn()
    result = redeem(net, [r] * 10)
    assert_one_ok(result, 10)
    assert result.received < 1.5 * first.received and result.lost < 1.5 * first.received
    assert_redeemed(net, r)


@pytest.fixture(scope="module")
def disbursing(net: SimpleNamespace) -> SimpleNamespace:
    """As on prd, GameState sends 10% of a payment to the Treasury and 90% to the team"""
    n = new_game_state("20t", net.mainer)
    set_buffer(n, OWN_CYCLES)
    transfer(account(n.game_state), ICP, ADMIN)  # for the ledger fees
    n.treasury = create_canister("1t")
    ok(call(n.game_state, "setTreasuryCanisterId", f'("{n.treasury}")'))
    assert "true" in ok(call(n.game_state, "toggleDisburseFundsToTreasuryFlagAdmin"))
    assert "true" in ok(call(n.game_state, "toggleDisburseFundsToTeamFlagAdmin"))
    return n


def shares_paid(net: SimpleNamespace) -> tuple[int, int]:
    """What the Treasury and the team have received"""
    wallet = re.sub("(..)", r"\\\1", TEAM_WALLET)
    team = call(ICP_LEDGER, "account_balance", f'(record {{ account = blob "{wallet}" }})', query=True)
    return balance(net.treasury), int(re.search(r"e8s = (\d+)", team).group(1))


@pytest.mark.parametrize(("method", "amount", "calls"), [(TOP_UP, ICP // 10, 1), (CREATE, ICP, 1), (TOP_UP, ICP // 10, 10)])
def test__the_shares_of_equal_payments(disbursing: SimpleNamespace, method: str, amount: int, calls: int) -> None:
    """The ICP ledger refuses a second equal transfer to the team at the same ledger time, unless its memo differs"""
    net = disbursing
    blocks = [pay(net, amount) for _ in range(calls)]
    treasury, team = shares_paid(net)
    first_payout = next_block()
    result = redeem(net, [redemption(net, method, block) for block in blocks])
    assert len(result.ok) == calls, result

    # GameState does not wait for the payouts
    expected = (calls * amount // 10, calls * amount * 9 // 10)
    deadline = time.monotonic() + 30
    while True:
        now = shares_paid(net)
        paid = (now[0] - treasury, now[1] - team)
        if paid == expected or time.monotonic() > deadline:
            break
        time.sleep(0.5)
    assert paid == expected
    wait_until(lambda: "vec {}" in ok(call(net.game_state, "getFailedTeamPayoutsAdmin", query=True)), 10)

    payouts = call(ICP_LEDGER, "query_blocks", f"(record {{ start = {first_payout} : nat64; length = 100 : nat64 }})", query=True)
    assert set(blocks) <= {int(memo) for memo in re.findall(r"\bmemo = (\d+)", payouts)}
