"""Test that GameState redeems a payment once, also when calls with the same payment run at the same time

`make test-payments PAYMENT_TESTS=test_payment_once.py` runs it, on the same kind of network as test_payments.py.
It needs in $WASM_DIR: game_state_canister.wasm and .did, and mainer_canister.wasm.
With `pytest -s` it prints one line per case, with the cycles measured from the canister balances.
"""

import asyncio
import hashlib
import json
import time
import uuid
from types import SimpleNamespace

import httpx
import pytest
from icp_agent import Agent, Client
from icp_canister import Canister
from icp_identity import Identity
from test_payments import (
    ADMIN,
    ALREADY_REDEEMED,
    BUYER,
    ICP,
    WASM_DIR,
    account,
    bound_memo,
    call,
    create_canister,
    icp,
    install,
    mainer_fields,
    manage,
    ok,
    transfer,
)

GAME_STATE_WASM = "game_state_canister.wasm"
TOP_UP, TOP_UP_ANY, CREATE = "topUpCyclesForMainerAgent", "topUpCyclesForAnyMainerAgent", "createUserMainerAgent"
CONFIG = {"mainerAgentCanisterType": {"ShareAgent": None}, "selectedLLM": [], "cyclesForMainer": 0, "subnetCtrl": "", "subnetLlm": ""}


def cycles(canister: str) -> int:
    status = json.loads(manage("status", canister, "--json"))
    return int(str(status["cycles"]).replace("_", ""))


@pytest.fixture(scope="module")
def net() -> SimpleNamespace:
    """GameState with one mAIner of the buyer. As on prd: a balance above the buffer and a bonus of 20%."""
    n = SimpleNamespace(buyer=icp("identity", "principal", "--identity", BUYER), game_state=create_canister("60t"))
    install(n.game_state, GAME_STATE_WASM, "--mode", "install")
    print("\nGameState wasm sha256:", hashlib.sha256((WASM_DIR / GAME_STATE_WASM).read_bytes()).hexdigest())

    n.mainer = create_canister("3t")
    install(n.mainer, "mainer_canister.wasm", "--mode", "install")
    ok(call(n.mainer, "setGameStateCanisterId", f'("{n.game_state}")'))
    # Only a registered mAInerCreator may add a mAIner that a user owns
    admin = icp("identity", "principal", "--identity", ADMIN)
    ok(call(n.game_state, "addOfficialCanister", f'(record {{ address = "{admin}"; subnet = ""; canisterType = variant {{ MainerCreator }} }})'))
    ok(call(n.game_state, "addMainerAgentCanister", f"(record {{ {mainer_fields(n.mainer, n.buyer, 1)} }})"))

    ok(call(n.game_state, "setProtocolCyclesBalanceBuffer", "(0 : nat)"))
    ok(call(n.game_state, "setBonusCyclesTopupInPercent", "(20 : nat)"))
    ok(call(n.game_state, "setIcpForShareAgentAdmin", "(1 : nat64)"))
    ok(call(n.game_state, "setLimitForCreatingMainerAdmin", "(record { mainerType = variant { ShareAgent }; newLimit = 100 : nat })"))
    ok(call(n.game_state, "togglePauseProtocolFlagAdmin"))
    assert "flag = false" in call(n.game_state, "getPauseProtocolFlag", query=True)

    url = json.loads(icp("network", "status", "local", "--json"))["api_url"].rstrip("/")
    print("network topology:", httpx.get(f"{url}/_/topology").text[:3000])
    buyer = Identity.from_pem(icp("identity", "export", BUYER))
    assert str(buyer.sender()) == n.buyer
    # The nonce makes calls with the same argument different calls
    agent = Agent(buyer, Client(url), nonce_factory=lambda: uuid.uuid4().bytes)
    n.actor = Canister(agent, n.game_state, (WASM_DIR / "game_state_canister.did").read_text())
    return n


def pay(net: SimpleNamespace, amount: int) -> int:
    """The buyer pays. The memo names the mAIner, which only topUpCyclesForAnyMainerAgent needs."""
    return transfer(account(net.game_state), amount, BUYER, memo=bound_memo(net.mainer))


def argument(net: SimpleNamespace, method: str, block: int) -> dict:
    if method == TOP_UP_ANY:
        return {"paymentTransactionBlockId": block, "mainerAgentAddress": net.mainer}
    if method == CREATE:
        return {"paymentTransactionBlockId": block, "owner": [], "mainerConfig": CONFIG}
    entry = {
        "address": net.mainer,
        "subnet": "",
        "canisterType": {"MainerAgent": {"ShareAgent": None}},
        "creationTimestamp": 1,
        "createdBy": net.buyer,
        "ownedBy": net.buyer,
        "status": {"Running": None},
        "mainerConfig": CONFIG,
    }
    return {"paymentTransactionBlockId": block, "mainerAgent": entry}


def redeem(net: SimpleNamespace, method: str, block: int, calls: int, spacing: float = 0) -> SimpleNamespace:
    """Redeem one payment with a number of calls, each sent `spacing` seconds after the previous one, without waiting for an answer"""
    argument_ = argument(net, method, block)
    sent, answered = [], []

    async def one(i: int) -> dict:
        await asyncio.sleep(i * spacing)
        sent.append(time.monotonic())
        # The certificate of a local network is not signed with the root key of mainnet
        (answer,) = await getattr(net.actor, f"{method}_async")(argument_, verify_certificate=False)
        answered.append(time.monotonic())
        return answer.get("value", answer)

    async def all_calls() -> list:
        return await asyncio.gather(*(one(i) for i in range(calls)), return_exceptions=True)

    game_state, mainer = cycles(net.game_state), cycles(net.mainer)
    answers = asyncio.run(all_calls())
    result = SimpleNamespace(
        ok=[a["Ok"] for a in answers if isinstance(a, dict) and "Ok" in a],
        err=[a["Err"] for a in answers if isinstance(a, dict) and "Err" in a],
        failed=[repr(a) for a in answers if not isinstance(a, dict)],
        received=cycles(net.mainer) - mainer,
        lost=game_state - cycles(net.game_state),
    )
    times = [round(t - min(sent), 2) for t in (max(sent), min(answered, default=min(sent)), max(answered, default=min(sent)))]
    print(
        f"\nCASE {method} calls={calls} spacing={spacing} ok={len(result.ok)} err={len(result.err)} failed={len(result.failed)} "
        f"mainer_received={result.received:,} game_state_lost={result.lost:,} last_sent/first_answer/last_answer={times}s"
    )
    print("  errors:", sorted({str(e) for e in result.err + result.failed}))
    return result


def paid_entries(net: SimpleNamespace) -> int:
    return call(net.game_state, "getMainerAgentCanistersForUser", identity=BUYER, query=True).count("Paid")


@pytest.fixture(scope="module")
def paid_once(net: SimpleNamespace) -> int:
    """The cycles that the mAIner gets for one payment of 0.1 ICP, redeemed by one call"""
    block = pay(net, ICP // 10)
    first = redeem(net, TOP_UP, block, 1)
    second = redeem(net, TOP_UP, block, 1)
    assert len(first.ok) == 1 and first.received > 0
    assert len(second.err) == 1 and ALREADY_REDEEMED in str(second.err), second
    assert second.received < first.received // 100
    return first.received


def test__one_call_after_the_other(paid_once: int) -> None:
    assert paid_once > 0


@pytest.mark.parametrize(("method", "calls"), [(TOP_UP, 10), (TOP_UP, 50), (TOP_UP_ANY, 10)])
def test__top_up_calls_at_the_same_time(net: SimpleNamespace, paid_once: int, method: str, calls: int) -> None:
    assert cycles(net.game_state) > 2 * calls * paid_once, "GameState needs more cycles for this case"
    block = pay(net, ICP // 10)
    result = redeem(net, method, block, calls)
    print(f"  paid once={paid_once:,} received/paid once={result.received / paid_once:.2f} lost/paid once={result.lost / paid_once:.2f}")
    later = redeem(net, method, block, 1)
    assert ALREADY_REDEEMED in str(later.err), later
    assert not result.failed
    assert (len(result.ok), len(result.err)) == (1, calls - 1)
    assert result.received < 1.5 * paid_once and result.lost < 1.5 * paid_once


@pytest.mark.parametrize("spacing", [0, 0.2])
def test__creation_calls_at_the_same_time(net: SimpleNamespace, spacing: float) -> None:
    """GameState keeps one entry per timestamp, so calls that start in the same block share an entry"""
    before = paid_entries(net)
    result = redeem(net, CREATE, pay(net, ICP), 10, spacing)
    entries = paid_entries(net) - before
    print(f"  paid entries={entries} timestamps in the answers={len({a['creationTimestamp'] for a in result.ok})}")
    assert not result.failed
    assert (len(result.ok), len(result.err)) == (1, 9)
    assert entries == 1
