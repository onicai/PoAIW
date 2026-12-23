"""Test the payment checks, the marketplace, and mAIner creation and upgrades of GameState against a real ICP ledger

The smoke tests in ../test run on a dfx network without an ICP ledger, so they can't make a payment.
This suite runs on an icp-cli local network, which has the ICP ledger, the CMC and the cycles ledger.
It installs the GameState of the last release first and upgrades it to the new build, as on prd.

`make test-payments` runs it, and test_payment_once.py and test_payouts.py after it. It needs in $WASM_DIR:
  game_state_canister.wasm, mainer_canister.wasm, mainer_creator_canister.wasm, funnai_treasury_canister.wasm: the new build
  released/game_state_canister.wasm and .did: the release to upgrade from
  icrc1_ledger.wasm.gz: an ICRC-1 ledger, for FUNNAI
  mainer_creator_stub.wasm: MainerCreatorStub.mo
"""

import base64
import os
import re
import subprocess
import time
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from concurrent.futures import Future, ThreadPoolExecutor
from pathlib import Path
from types import SimpleNamespace

import pytest

HERE = Path(__file__).parent
WASM_DIR = Path(os.environ["WASM_DIR"]).resolve()
ICP_LEDGER = "ryjl3-tyaaa-aaaaa-aaaba-cai"
ICP_MINTER = "rrkah-fqaaa-aaaaa-aaaaq-cai"
ICP = 100_000_000
FEE = 10_000
PRICE = 2 * ICP
SUBACCOUNT = "opt vec {" + "0:nat8;" * 31 + "7:nat8}"
MEMO_WEBSITE = "opt vec {173:nat8}"

ADMIN, SELLER, BUYER, STRANGER = "pay-admin", "pay-seller", "pay-buyer", "pay-stranger"

ALREADY_REDEEMED = "Already redeemd"
NOT_DIRECT = "Payment must be sent by the payer with icrc1_transfer or transfer, not pulled with icrc2_transfer_from"
NOT_PAYER = "Payment was not sent from the main account of the payer"
CLOSED = "The marketplace is currently closed"
RUNNING = "This mAIner is being bought right now"
CREATING = "This mAIner is being created right now"
RESERVATION_SECONDS = 120
SELLER_AMOUNT = PRICE * 90 // 100 - FEE  # the protocol keeps 10%
FEE_ON_ITS_WAY = "The protocol fee is on its way to the Treasury"
FEE_STAYED = "Failed to send the protocol fee to the Treasury"


def icp(*args: str) -> str:
    result = subprocess.run(["icp", *args], cwd=HERE, capture_output=True, text=True, check=False)
    assert result.returncode == 0, f"icp {' '.join(args)}\n{result.stdout}\n{result.stderr}"
    return result.stdout.strip()


def call(canister: str, method: str, argument: str = "()", identity: str = ADMIN, query: bool = False) -> str:
    """Call a canister. The answer has single spaces, no underscores in its numbers and no escaped apostrophes."""
    options = ["--query"] if query else []
    out = icp("canister", "call", canister, method, argument, "-e", "local", "--identity", identity, "-o", "candid", *options)
    return re.sub(r"(?<=\d)_(?=\d)", "", re.sub(r"\s+", " ", out)).replace("\\'", "'")


def ok(answer: str) -> str:
    assert "Ok" in answer and "Err" not in answer, answer
    return answer


def ok_nat(answer: str) -> int:
    match = re.search(r"Ok = (\d+)", ok(answer))
    assert match, answer
    return int(match.group(1))


def refused(answer: str, reason: str) -> None:
    assert "Err" in answer and reason in answer, answer


def account(principal: str, subaccount: str = "null") -> str:
    return f'record {{ owner = principal "{principal}"; subaccount = {subaccount} }}'


def text_memo(text: str) -> str:
    return f'opt blob "{text}"'


def principal_bytes(canister: str) -> bytes:
    raw = canister.replace("-", "").upper()
    return base64.b32decode(raw + "=" * (-len(raw) % 8))[4:]


def bound_memo(mainer: str) -> str:
    return "opt vec {" + ";".join(f"{b}:nat8" for b in b"\xad" + principal_bytes(mainer)) + "}"


def text_hash(text: str) -> int:
    """Text.hash of mo:base"""
    x = 5381
    for char in text:
        x = (x * 33 + ord(char)) % 2**32
    return x


def balance(principal: str, ledger: str = ICP_LEDGER) -> int:
    return int(re.search(r"\d+", call(ledger, "icrc1_balance_of", f"({account(principal)})", query=True)).group())


def next_block() -> int:
    answer = call(ICP_LEDGER, "query_blocks", "(record { start = 0 : nat64; length = 0 : nat64 })", query=True)
    return int(re.search(r"chain_length = (\d+)", answer).group(1))


def transfer(to: str, amount: int, identity: str, memo: str = MEMO_WEBSITE, subaccount: str = "null", ledger: str = ICP_LEDGER) -> int:
    return ok_nat(call(ledger, "icrc1_transfer", f"(record {{ to = {to}; amount = {amount} : nat; fee = null; memo = {memo}; from_subaccount = {subaccount}; created_at_time = null }})", identity))


def approve(spender: str, amount: int, identity: str, ledger: str = ICP_LEDGER) -> None:
    ok(call(ledger, "icrc2_approve", f"(record {{ spender = {account(spender)}; amount = {amount} : nat; fee = null; memo = null; from_subaccount = null; created_at_time = null; expected_allowance = null; expires_at = null }})", identity))


def pull(owner: str, to: str, amount: int, spender: str, memo: str, ledger: str = ICP_LEDGER) -> int:
    return ok_nat(call(ledger, "icrc2_transfer_from", f"(record {{ from = {account(owner)}; to = {to}; amount = {amount} : nat; fee = null; memo = {memo}; spender_subaccount = null; created_at_time = null }})", spender))


def manage(*args: str) -> str:
    return icp("canister", *args, "-e", "local", "--identity", ADMIN)


def create_canister(cycles: str) -> str:
    return manage("create", "--detached", "-q", "--cycles", cycles).split()[-1]


def install(canister: str, wasm: str, *options: str) -> None:
    manage("install", canister, "--wasm", str(WASM_DIR / wasm), "-y", *options)


def upgrade(net: SimpleNamespace) -> None:
    manage("stop", net.game_state)
    install(net.game_state, "game_state_canister.wasm", "--mode", "upgrade", "--wasm-memory-persistence", "keep")
    manage("start", net.game_state)


def funnai_ledger(game_state: str, owners: list[str], minter: str = "") -> str:
    """A FUNNAI ledger with 100 FUNNAI for each owner, and GameState open for FUNNAI top-ups. GameState mints, or the given minter."""
    ledger = create_canister("5t")
    balances = "; ".join(f"record {{ {account(owner)}; {100 * ICP} : nat }}" for owner in owners)
    init = (
        f'(variant {{ Init = record {{ decimals = opt (8 : nat8); token_symbol = "FUNNAI"; token_name = "FUNNAI"; transfer_fee = 1 : nat; metadata = vec {{}}; '
        f"feature_flags = opt record {{ icrc2 = true }}; minting_account = {account(minter or game_state)}; initial_balances = vec {{ {balances} }}; "
        f'archive_options = record {{ num_blocks_to_archive = 1000 : nat64; trigger_threshold = 2000 : nat64; controller_id = principal "{game_state}" }} }} }})'
    )
    install(ledger, "icrc1_ledger.wasm.gz", "--mode", "install", "--args", init)
    ok(call(game_state, "setTokenLedgerCanisterId", f'("{ledger}")'))
    ok(call(game_state, "setCyclesBalanceThresholdFunnaiTopups", "(0 : nat)"))
    ok(call(game_state, "setFunnaiCyclesPrice", "(100_000_000_000 : nat)"))
    return ledger


CONFIG = 'record { mainerAgentCanisterType = variant { ShareAgent }; selectedLLM = null; cyclesForMainer = 0 : nat; subnetCtrl = ""; subnetLlm = "" }'


def mainer_fields(address: str, owner: str, timestamp: int, status: str = "Running") -> str:
    return (
        f'address = "{address}"; subnet = ""; canisterType = variant {{ MainerAgent = variant {{ ShareAgent }} }}; '
        f'creationTimestamp = {timestamp} : nat64; createdBy = principal "{owner}"; ownedBy = principal "{owner}"; '
        f"status = variant {{ {status} }}; mainerConfig = {CONFIG}"
    )


def save_state(net: SimpleNamespace) -> dict:
    """Every query of the released interface without arguments. The order in a list may differ."""
    did = (WASM_DIR / "released/game_state_canister.did").read_text()
    methods = re.findall(r"^\s*(\w+)\s*:\s*\(\s*\)\s*->\s*\([^()]*\)\s*query;", did, re.M)
    assert len(methods) > 50, methods
    with ThreadPoolExecutor(8) as pool:
        answers = pool.map(lambda m: call(net.game_state, m, query=True), methods)
    return {m: sorted(a.split()) for m, a in zip(methods, answers)}


@pytest.fixture(scope="module")
def net() -> SimpleNamespace:
    """The released GameState with mAIners, a listing and a reservation, upgraded to the new build"""
    ids = {name: icp("identity", "principal", "--identity", name) for name in (ADMIN, SELLER, BUYER, STRANGER)}
    n = SimpleNamespace(ids=ids, game_state=create_canister("60t"))
    install(n.game_state, "released/game_state_canister.wasm", "--mode", "install")

    # Only a registered mAInerCreator may add a mAIner that a user owns, and an entry can't be removed. So an
    # identity is registered too. GameState buys through the first entry of its HashMap, by hash: the real
    # mAInerCreator must come first (an even hash) and the registrar second (an odd one).
    n.registrar, registrar_principal = next(r for r in map(registrar_identity, range(100)) if text_hash(r[1]) % 2 == 1)
    n.creator = create_canister("5t")
    while text_hash(n.creator) % 2 == 1:
        n.creator = create_canister("5t")
    install(n.creator, "mainer_creator_canister.wasm", "--mode", "install")
    ok(call(n.creator, "setMasterCanisterId", f'("{n.game_state}")'))
    for address in (n.creator, registrar_principal):
        ok(call(n.game_state, "addOfficialCanister", f'(record {{ address = "{address}"; subnet = ""; canisterType = variant {{ MainerCreator }} }})'))

    n.mainers = {}
    for i, (name, owner) in enumerate([("sold", SELLER), ("sellers", SELLER), ("buyers", BUYER), ("traded", SELLER)]):
        address = create_canister("3t")
        install(address, "mainer_canister.wasm", "--mode", "install")
        ok(call(address, "setGameStateCanisterId", f'("{n.game_state}")'))
        manage("settings", "update", address, "--add-controller", n.creator, "-f")
        ok(call(address, "assignAdminRole", f'(record {{ "principal" = "{ids[owner]}"; role = variant {{ AdminQuery }}; note = "mAIner owner" }})'))
        n.mainers[name] = SimpleNamespace(address=address, timestamp=i + 1)
        ok(call(n.game_state, "addMainerAgentCanister", f"(record {{ {mainer_fields(address, ids[owner], i + 1)} }})", n.registrar))

    # As on prd: fees go to the Treasury, which keeps them in ICP
    n.treasury = create_canister("5t")
    install(n.treasury, "funnai_treasury_canister.wasm", "--mode", "install")
    ok(call(n.treasury, "setMasterCanisterId", f'("{n.game_state}")'))
    assert "false" in ok(call(n.treasury, "toggleConvertIcpToFunnaiFlagAdmin"))
    ok(call(n.game_state, "setTreasuryCanisterId", f'("{n.treasury}")'))
    assert "true" in ok(call(n.game_state, "toggleDisburseFundsToTreasuryFlagAdmin"))

    ok(call(n.game_state, "setProtocolCyclesBalanceBuffer", "(0 : nat)"))
    ok(call(n.game_state, "setIcpForShareAgentAdmin", "(1 : nat64)"))
    ok(call(n.game_state, "setIcpForWhitelistShareAgentAdmin", "(1 : nat64)"))
    ok(call(n.game_state, "setLimitForCreatingMainerAdmin", "(record { mainerType = variant { ShareAgent }; newLimit = 100 : nat })"))
    ok(call(n.game_state, "togglePauseWhitelistMainerCreationFlagAdmin"))
    ok(call(n.game_state, "togglePauseCyclesTopupAdmin"))
    ok(call(n.game_state, "togglePauseProtocolFlagAdmin"))
    assert "flag = false" in call(n.game_state, "getPauseProtocolFlag", query=True)

    n.account = account(n.game_state)
    n.redeemed_before_upgrade = transfer(n.account, ICP // 10, BUYER)
    ok(top_up(n, "buyers", BUYER, n.redeemed_before_upgrade))
    ok(call(n.game_state, "setMarketplaceOpenAdmin", "(true)"))
    ok(list_mainer(n, "sold"))
    ok(reserve(n, "sold"))

    before = save_state(n)
    upgrade(n)
    after = save_state(n)
    n.state_changes = {m: (before[m], after[m]) for m in before if before[m] != after[m]}
    return n


def new_identity(name: str) -> str:
    """The principal of a test identity, created when it does not exist yet. The network gave it no ICP."""
    if name not in icp("identity", "list").split():
        icp("identity", "new", name, "--storage", "plaintext")
    return icp("identity", "principal", "--identity", name)


def registrar_identity(i: int) -> tuple[str, str]:
    name = f"pay-registrar-{i}"
    return name, new_identity(name)


def top_up(net: SimpleNamespace, mainer: str, identity: str, block: int, method: str = "topUpCyclesForMainerAgent", owner: str = "") -> str:
    m = net.mainers[mainer]
    fields = mainer_fields(m.address, net.ids[owner or identity], m.timestamp)
    return call(net.game_state, method, f"(record {{ paymentTransactionBlockId = {block} : nat64; mainerAgent = record {{ {fields} }} }})", identity)


def top_up_any(net: SimpleNamespace, mainer: str, identity: str, block: int) -> str:
    return call(net.game_state, "topUpCyclesForAnyMainerAgent", f'(record {{ paymentTransactionBlockId = {block} : nat64; mainerAgentAddress = "{net.mainers[mainer].address}" }})', identity)


def create_mainer(net: SimpleNamespace, identity: str, block: int) -> str:
    return call(net.game_state, "createUserMainerAgent", f"(record {{ paymentTransactionBlockId = {block} : nat64; owner = null; mainerConfig = {CONFIG} }})", identity)


def creation(net: SimpleNamespace, method: str, owner: str, timestamp: int, identity: str = "", status: str = "Paid", cycles: int = 0) -> str:
    fields = mainer_fields("", net.ids[owner], timestamp, status).replace("cyclesForMainer = 0", f"cyclesForMainer = {cycles}")
    return call(net.game_state, method, f"(record {{ {fields} }})", identity or owner)


def spin_up(net: SimpleNamespace, owner: str, timestamp: int, status: str = "Paid") -> str:
    return creation(net, "spinUpMainerControllerCanister", owner, timestamp, status=status)


def timestamps(answer: str) -> list[int]:
    return [int(t) for t in re.findall(r"creationTimestamp = (\d+)", answer)]


def mainers_of(net: SimpleNamespace, identity: str) -> str:
    return call(net.game_state, "getMainerAgentCanistersForUser", identity=identity, query=True)


def created(net: SimpleNamespace) -> int:
    return int(re.search(r"\d+", call(net.creator, "getCreated", query=True)).group())


def use_stub_as_share_service(net: SimpleNamespace) -> None:
    ok(call(net.game_state, "addOfficialCanister", f'(record {{ address = "{net.creator}"; subnet = ""; canisterType = variant {{ MainerAgent = variant {{ ShareService }} }} }})'))


def list_mainer(net: SimpleNamespace, mainer: str, identity: str = SELLER, price: int = PRICE) -> str:
    return call(
        net.game_state,
        "icrc37_approve_tokens",
        f"(vec {{ record {{ token_id = {price} : nat; approval_info = record {{ spender = {net.account}; from_subaccount = null; expires_at = null; created_at_time = null; memo = {text_memo(net.mainers[mainer].address)} }} }} }})",
        identity,
    )


def cancel_listing(net: SimpleNamespace, mainer: str) -> str:
    return call(net.game_state, "icrc37_revoke_token_approvals", f"(vec {{ record {{ token_id = {PRICE} : nat; spender = null; from_subaccount = null; created_at_time = null; memo = {text_memo(net.mainers[mainer].address)} }} }})", SELLER)


def reserve(net: SimpleNamespace, mainer: str, identity: str = BUYER) -> str:
    return call(net.game_state, "reserveMarketplaceListedMainer", f'(record {{ address = "{net.mainers[mainer].address}" }})', identity)


def cancel_reservation(net: SimpleNamespace, mainer: str, identity: str = BUYER) -> str:
    return call(net.game_state, "cancelMarketplaceReservation", f'(record {{ address = "{net.mainers[mainer].address}" }})', identity)


def purchase(net: SimpleNamespace, mainer: str, identity: str = BUYER) -> str:
    return call(net.game_state, "icrc37_transfer_from", f"(vec {{ record {{ token_id = {PRICE} : nat; from = {account(net.ids[SELLER])}; to = {account(net.ids[identity])}; spender_subaccount = null; created_at_time = null; memo = {text_memo(net.mainers[mainer].address)} }} }})", identity)


def owns(net: SimpleNamespace, mainer: str, identity: str) -> bool:
    return net.mainers[mainer].address in call(net.game_state, "getMainerAgentCanistersForUser", identity=identity, query=True)


def is_listed(net: SimpleNamespace, mainer: str) -> bool:
    return net.mainers[mainer].address in call(net.game_state, "getMarketplaceMainerListings", query=True)


def is_reserved(net: SimpleNamespace, mainer: str) -> bool:
    return "true" in call(net.game_state, "isMainerReservedOnMarketplaceAdmin", f'("{net.mainers[mainer].address}")', query=True)


def assert_no_reservation(net: SimpleNamespace, mainer: str) -> None:
    assert not is_reserved(net, mainer)
    for identity in (SELLER, BUYER, STRANGER):
        assert "null" in call(net.game_state, "getUserMarketplaceReservation", identity=identity, query=True)


def failures(net: SimpleNamespace) -> list[str]:
    answer = call(net.game_state, "getMainerTransferFailuresAdmin", query=True)
    assert "Ok = vec" in answer, answer
    return re.findall(r'failureReason = "([^"]*)', answer)


def settled_failures(net: SimpleNamespace) -> list[str]:
    """The failures once no protocol fee is on its way any more"""
    wait_until(lambda: not any(f.startswith(FEE_ON_ITS_WAY) for f in failures(net)))
    return failures(net)


def wait_until(condition: Callable[[], bool], seconds: int = 60) -> None:
    deadline = time.monotonic() + seconds
    while not condition():
        assert time.monotonic() < deadline, "timeout"
        time.sleep(0.5)


@pytest.fixture
def stub(net: SimpleNamespace) -> Iterator[None]:
    """MainerCreatorStub.mo in place of the real mAInerCreator"""
    install(net.creator, "mainer_creator_stub.wasm", "--mode", "reinstall")
    yield
    install(net.creator, "mainer_creator_canister.wasm", "--mode", "reinstall")
    ok(call(net.creator, "setMasterCanisterId", f'("{net.game_state}")'))


@contextmanager
def held(net: SimpleNamespace, method: str, action: Callable[[], str]) -> Iterator[Future[str]]:
    """Run the action in the background, and hold it in the stub's method until the end of the with block"""
    call(net.creator, "hold", f'("{method}")')
    with ThreadPoolExecutor(1) as pool:
        running = pool.submit(action)
        try:
            wait_until(lambda: "true" in call(net.creator, "isWaiting", query=True), 20)
            yield running
        finally:
            call(net.creator, "hold", '("")')


def test__upgrade_keeps_the_state(net: SimpleNamespace) -> None:
    assert not net.state_changes
    refused(top_up(net, "buyers", BUYER, net.redeemed_before_upgrade), ALREADY_REDEEMED)


# The marketplace switch


def test__marketplace_closed(net: SimpleNamespace) -> None:
    """It is still open after the upgrade. Once closed, nothing new is accepted and no ICP is taken; cancelling works."""
    assert "flag = true" in ok(call(net.game_state, "getMarketplaceOpenFlag", query=True))
    ok(call(net.game_state, "setMarketplaceOpenAdmin", "(false)"))
    assert "flag = false" in ok(call(net.game_state, "getMarketplaceOpenFlag", identity=STRANGER, query=True))
    approve(net.game_state, PRICE + FEE, BUYER)
    before = balance(net.ids[BUYER])
    refused(purchase(net, "sold"), CLOSED)
    assert balance(net.ids[BUYER]) == before
    refused(list_mainer(net, "sellers"), CLOSED)
    ok(cancel_reservation(net, "sold"))
    refused(reserve(net, "sold"), CLOSED)
    ok(cancel_listing(net, "sold"))


def test__only_a_controller_sets_the_switch(net: SimpleNamespace) -> None:
    for identity in (SELLER, "anonymous"):
        refused(call(net.game_state, "setMarketplaceOpenAdmin", "(true)", identity), "Unauthorized")
    assert "flag = false" in call(net.game_state, "getMarketplaceOpenFlag", query=True)


def test__marketplace_open_and_the_purchase_block(net: SimpleNamespace) -> None:
    """A purchase works when open. Its payment can't be redeemed for anything else, also after an upgrade."""
    ok(call(net.game_state, "setMarketplaceOpenAdmin", "(true)"))
    ok(list_mainer(net, "sold"))
    ok(reserve(net, "sold"))
    approve(net.game_state, PRICE + FEE, BUYER)
    block = next_block()
    seller_before, buyer_before = balance(net.ids[SELLER]), balance(net.ids[BUYER])
    ok(purchase(net, "sold"))
    assert balance(net.ids[BUYER]) == buyer_before - PRICE - FEE
    assert balance(net.ids[SELLER]) == seller_before + SELLER_AMOUNT
    assert owns(net, "sold", BUYER) and not owns(net, "sold", SELLER)
    assert not is_listed(net, "sold") and not settled_failures(net)
    assert_no_reservation(net, "sold")

    upgrade(net)
    assert "flag = true" in ok(call(net.game_state, "getMarketplaceOpenFlag", query=True))
    refused(top_up(net, "sold", BUYER, block), ALREADY_REDEEMED)
    refused(top_up_any(net, "sold", BUYER, block), ALREADY_REDEEMED)
    refused(create_mainer(net, BUYER, block), ALREADY_REDEEMED)

    ok(call(net.game_state, "setMarketplaceOpenAdmin", "(false)"))
    refused(list_mainer(net, "sellers"), CLOSED)


# Purchases that fail, and calls during a purchase


def test__failed_purchase(net: SimpleNamespace) -> None:
    """The buyer gets the ICP back, the seller keeps the mAIner, and it is for sale again"""
    ok(call(net.game_state, "setMarketplaceOpenAdmin", "(true)"))
    ok(list_mainer(net, "traded"))

    ok(reserve(net, "traded"))
    before = balance(net.ids[BUYER])
    refused(purchase(net, "traded"), "InsufficientAllowance")
    assert balance(net.ids[BUYER]) == before
    assert_no_reservation(net, "traded")

    ok(reserve(net, "traded"))
    approve(net.game_state, PRICE + FEE, BUYER)
    before, treasury_before = balance(net.ids[BUYER]), balance(net.treasury)
    manage("stop", net.creator)
    try:
        refused(purchase(net, "traded"), "ICP refunded")
    finally:
        manage("start", net.creator)
    assert balance(net.ids[BUYER]) == before - 2 * FEE
    assert owns(net, "traded", SELLER) and not owns(net, "traded", BUYER)
    assert is_listed(net, "traded") and not failures(net)
    assert balance(net.treasury) == treasury_before
    assert_no_reservation(net, "traded")


def test__calls_during_a_purchase(net: SimpleNamespace, stub: None) -> None:
    """Nothing changes the reservation until the purchase ends, also not its expiry. The seller is paid even if a later step fails."""
    for identity in (BUYER, STRANGER):
        approve(net.game_state, PRICE + FEE, identity)
    seller_before, buyer_before, stranger_before = (balance(net.ids[i]) for i in (SELLER, BUYER, STRANGER))
    ok(reserve(net, "traded"))
    reserved_at = time.monotonic()
    refused(purchase(net, "traded", STRANGER), "Unauthorized")

    time.sleep(RESERVATION_SECONDS - 25)
    assert is_reserved(net, "traded")

    def assert_locked() -> None:
        refused(cancel_reservation(net, "traded", SELLER), RUNNING)
        refused(cancel_reservation(net, "traded", BUYER), RUNNING)
        refused(reserve(net, "traded", STRANGER), RUNNING)
        refused(purchase(net, "traded", BUYER), RUNNING)
        refused(purchase(net, "traded", STRANGER), RUNNING)
        refused(list_mainer(net, "traded"), RUNNING)
        assert "Cleared 0" in ok(call(net.game_state, "clearMarketplaceReservationsAdmin"))
        assert is_reserved(net, "traded") and not is_listed(net, "traded")

    with held(net, "assignAdminRoleOnMainerCanister", lambda: purchase(net, "traded")) as running:
        assert_locked()
        time.sleep(max(0, reserved_at + RESERVATION_SECONDS + 5 - time.monotonic()))
        assert_locked()
        assert not running.done()
    ok(running.result())

    assert balance(net.ids[SELLER]) == seller_before + SELLER_AMOUNT
    assert balance(net.ids[BUYER]) == buyer_before - PRICE - FEE
    assert owns(net, "traded", BUYER) and not owns(net, "traded", SELLER)
    (failure,) = settled_failures(net)
    assert failure.startswith("revokeAdminRoleOnMainerCanister failed")
    assert_no_reservation(net, "traded")

    refused(purchase(net, "traded", STRANGER), "Unauthorized")
    assert balance(net.ids[STRANGER]) == stranger_before

    # The lock is gone, also when the mAIner is sold again
    ok(list_mainer(net, "traded", BUYER))
    ok(reserve(net, "traded", STRANGER))
    ok(cancel_reservation(net, "traded", STRANGER))
    assert is_listed(net, "traded")
    ok(call(net.game_state, "setMarketplaceOpenAdmin", "(false)"))


# The protocol fee of a sale


def sell(net: SimpleNamespace, price: int = PRICE) -> list[str]:
    """Sell a mAIner to the other of the two players. Whatever happens to the fee, both get what they should.
    Returns the failures that the sale added."""
    seller, buyer = (SELLER, BUYER) if owns(net, "sold", SELLER) else (BUYER, SELLER)
    known = settled_failures(net)
    ok(call(net.game_state, "setMarketplaceOpenAdmin", "(true)"))
    ok(list_mainer(net, "sold", seller, price))
    ok(reserve(net, "sold", buyer))
    approve(net.game_state, price + FEE, buyer)
    seller_before, buyer_before = balance(net.ids[seller]), balance(net.ids[buyer])
    ok(purchase(net, "sold", buyer))
    ok(call(net.game_state, "setMarketplaceOpenAdmin", "(false)"))
    assert balance(net.ids[seller]) == seller_before + price * 90 // 100 - FEE
    assert balance(net.ids[buyer]) == buyer_before - price - FEE
    assert owns(net, "sold", buyer) and not owns(net, "sold", seller)
    assert_no_reservation(net, "sold")
    return [f for f in failures(net) if f not in known]


def notified(net: SimpleNamespace, amount: int) -> bool:
    return f"disbursementAmount = {amount:_}" in manage("logs", net.treasury)


@pytest.mark.parametrize("price", [PRICE, 150 * ICP])
def test__the_fee_goes_to_the_treasury(net: SimpleNamespace, price: int) -> None:
    """It pays for its own transfer, so the GameState is left with what it had. A fee above 10 ICP comes without a notification."""
    known = settled_failures(net)
    game_state_before, treasury_before = balance(net.game_state), balance(net.treasury)
    sell(net, price)
    assert settled_failures(net) == known
    assert balance(net.treasury) == treasury_before + price // 10 - FEE
    assert balance(net.game_state) == game_state_before
    if price // 10 <= 10 * ICP:
        wait_until(lambda: notified(net, price // 10 - FEE))
    else:
        time.sleep(5)
        assert not notified(net, price // 10 - FEE)


def test__a_treasury_that_does_not_answer(net: SimpleNamespace) -> None:
    """It has the ICP, and misses only the notification"""
    known, treasury_before = settled_failures(net), balance(net.treasury)
    manage("stop", net.treasury)
    try:
        sell(net)
        assert settled_failures(net) == known
    finally:
        manage("start", net.treasury)
    assert balance(net.treasury) == treasury_before + PRICE // 10 - FEE


def assert_fee_stays(net: SimpleNamespace, price: int, reason: str) -> None:
    game_state_before, treasury_before = balance(net.game_state), balance(net.treasury)
    sell(net, price)
    wait_until(lambda: any(reason in f for f in failures(net)))
    (failure,) = [f for f in failures(net) if reason in f]
    assert failure.startswith(FEE_STAYED) and str(price // 10) in failure
    assert balance(net.game_state) == game_state_before + price // 10
    assert balance(net.treasury) == treasury_before


def test__a_fee_above_the_cap_stays(net: SimpleNamespace) -> None:
    assert_fee_stays(net, 1001 * ICP, "It is above the cap")


def test__disbursing_is_off(net: SimpleNamespace) -> None:
    assert "false" in ok(call(net.game_state, "toggleDisburseFundsToTreasuryFlagAdmin"))
    try:
        assert_fee_stays(net, PRICE, "Disbursing to the treasury is off")
    finally:
        assert "true" in ok(call(net.game_state, "toggleDisburseFundsToTreasuryFlagAdmin"))


def test__the_ledger_refuses_the_fee(net: SimpleNamespace) -> None:
    """The ledger takes no fee for a transfer to its minting account, so it refuses one with a fee"""
    ok(call(net.game_state, "setTreasuryCanisterId", f'("{ICP_MINTER}")'))
    game_state_before = balance(net.game_state)
    try:
        sell(net)
        wait_until(lambda: any("BadFee" in f for f in failures(net)))
    finally:
        ok(call(net.game_state, "setTreasuryCanisterId", f'("{net.treasury}")'))
    (failure,) = [f for f in failures(net) if "BadFee" in f]
    assert failure.startswith(FEE_STAYED) and f"Not sent: {PRICE // 10 - FEE} e8s" in failure
    assert balance(net.game_state) == game_state_before + PRICE // 10


def test__an_admin_closes_a_failure(net: SimpleNamespace) -> None:
    """It leaves the list, and stays closed after an upgrade"""
    known = settled_failures(net)
    (transaction,) = re.findall(r"\btransactionId = (\d+)", call(net.game_state, "getMainerTransferFailuresAdmin", query=True))[:1]

    def close(identity: str) -> str:
        return call(net.game_state, "closeMainerTransferFailureAdmin", f'(record {{ transactionId = {transaction} : nat; note = "paid by hand" }})', identity)

    refused(close(SELLER), "Unauthorized")
    assert failures(net) == known
    ok(close(ADMIN))
    refused(close(ADMIN), "InvalidId")
    upgrade(net)
    assert len(failures(net)) == len(known) - 1
    resolved = ok(call(net.game_state, "getResolvedMainerTransferFailuresAdmin", query=True))
    assert f"transactionId = {transaction} " in resolved and 'resolvedNote = opt "paid by hand"' in resolved


def test__the_transfer_of_the_fee_traps(net: SimpleNamespace) -> None:
    """The entry that was made before the transfer stays"""
    ok(call(net.game_state, "setTreasuryCanisterId", '("no principal")'))
    game_state_before = balance(net.game_state)
    try:
        (failure,) = sell(net)
        time.sleep(5)
    finally:
        ok(call(net.game_state, "setTreasuryCanisterId", f'("{net.treasury}")'))
    assert failure in failures(net) and failure.startswith(FEE_ON_ITS_WAY) and str(PRICE // 10) in failure
    assert balance(net.game_state) == game_state_before + PRICE // 10


# The payment checks


def test__owner_top_up(net: SimpleNamespace) -> None:
    block = transfer(net.account, ICP // 10, BUYER)
    refused(top_up(net, "sellers", SELLER, block), NOT_PAYER)
    ok(top_up(net, "buyers", BUYER, block))
    refused(top_up(net, "buyers", BUYER, block), ALREADY_REDEEMED)


def test__payment_from_a_subaccount(net: SimpleNamespace) -> None:
    transfer(account(net.ids[BUYER], SUBACCOUNT), ICP, BUYER, memo="null")
    block = transfer(net.account, ICP // 10, BUYER, subaccount=SUBACCOUNT)
    refused(top_up(net, "buyers", BUYER, block), NOT_PAYER)


def test__payment_pulled_by_a_spender(net: SimpleNamespace) -> None:
    approve(net.ids[STRANGER], 10 * ICP, BUYER)
    block = pull(net.ids[BUYER], net.account, 2 * ICP, STRANGER, bound_memo(net.mainers["buyers"].address))
    refused(top_up(net, "buyers", BUYER, block), NOT_DIRECT)
    refused(top_up_any(net, "buyers", BUYER, block), NOT_DIRECT)
    refused(create_mainer(net, BUYER, block), "Payment verification failed")


def test__third_party_top_up(net: SimpleNamespace) -> None:
    """Paid by one principal and redeemed by another, as funnAI's scripts/official_topup.sh does"""
    block = transfer(net.account, ICP // 10, STRANGER, memo=bound_memo(net.mainers["buyers"].address))
    refused(top_up_any(net, "sellers", SELLER, block), "doesn't bind to target mAIner")
    assert "cyclesAdded" in ok(top_up_any(net, "buyers", SELLER, block))
    refused(top_up_any(net, "buyers", SELLER, block), ALREADY_REDEEMED)
    block = transfer(net.account, ICP // 10, STRANGER)
    refused(top_up_any(net, "buyers", STRANGER, block), "is missing or invalid")


def test__create_mainer(net: SimpleNamespace) -> None:
    block = transfer(net.account, ICP, BUYER)
    for identity in (SELLER, ADMIN):
        refused(create_mainer(net, identity, block), NOT_PAYER)
    assert "Paid" in ok(create_mainer(net, BUYER, block))
    refused(create_mainer(net, BUYER, block), ALREADY_REDEEMED)


def test__the_limit_of_mainers(net: SimpleNamespace) -> None:
    """At the limit no mAIner can be paid or unlocked. The payment stays good for when there is room again."""
    share_agent, own = "mainerType = variant { ShareAgent }", "mainerType = variant { Own }"

    def set_limit(mainer_type: str, limit: int) -> None:
        ok(call(net.game_state, "setLimitForCreatingMainerAdmin", f"(record {{ {mainer_type}; newLimit = {limit} : nat }})"))

    def unlock(config: str) -> str:
        return call(net.game_state, "unlockUserMainerAgent", f'(record {{ paymentTransactionBlockId = 0 : nat64; owner = opt principal "{net.ids[BUYER]}"; mainerConfig = {config} }})')

    count = ok_nat(call(net.game_state, "getNumberMainerAgentsAdmin", f"(record {{ {share_agent} }})", query=True))
    block = transfer(net.account, ICP, BUYER)
    set_limit(share_agent, count)
    try:
        refused(create_mainer(net, BUYER, block), "Limit of mAIners reached")
        refused(unlock(CONFIG), "Limit of mAIners reached")
        set_limit(share_agent, count + 1)
        assert "Paid" in ok(create_mainer(net, BUYER, block))
    finally:
        set_limit(share_agent, 100)

    assert ok_nat(call(net.game_state, "getNumberMainerAgentsAdmin", f"(record {{ {own} }})", query=True)) == 0
    set_limit(own, 0)
    refused(unlock(CONFIG.replace("ShareAgent", "Own")), "Limit of mAIners reached")


def test__whitelist_create_mainer(net: SimpleNamespace) -> None:
    unlocked = ok(call(net.game_state, "unlockUserMainerAgent", f'(record {{ paymentTransactionBlockId = 0 : nat64; owner = opt principal "{net.ids[BUYER]}"; mainerConfig = {CONFIG} }})'))
    fields = mainer_fields("", net.ids[BUYER], int(re.search(r"creationTimestamp = (\d+)", unlocked).group(1)), "Unlocked")

    def create(block: int) -> str:
        return call(net.game_state, "whitelistCreateUserMainerAgent", f"(record {{ paymentTransactionBlockId = {block} : nat64; owner = null; {fields} }})", BUYER)

    refused(create(transfer(net.account, ICP, STRANGER)), "Payment verification failed")
    refused(create(pull(net.ids[BUYER], net.account, ICP, STRANGER, "null")), "Payment verification failed")
    blocks = [transfer(net.account, ICP, BUYER) for _ in range(2)]
    with ThreadPoolExecutor(2) as pool:
        answers = sorted(pool.map(create, blocks), key=lambda a: "Err" in a)
    assert "Paid" in ok(answers[0])
    assert "Err" in answers[1], answers


def test__admin_completes_a_top_up(net: SimpleNamespace) -> None:
    """The owner must have paid, not the admin."""
    method = "completeTopUpCyclesForMainerAgentAdmin"
    refused(top_up(net, "buyers", ADMIN, transfer(net.account, ICP // 10, STRANGER), method, BUYER), "Payment verification failed")
    ok(top_up(net, "buyers", ADMIN, transfer(net.account, ICP // 10, BUYER), method, BUYER))


def set_minimum_top_up(net: SimpleNamespace, amount: int) -> None:
    ok(call(net.game_state, "setMinimumMainerTopUpAdmin", f"({amount} : nat)"))


def test__the_minimum_top_up(net: SimpleNamespace) -> None:
    """A smaller payment is not redeemed, so an admin can still complete it, or lower the minimum"""
    assert f"Ok = {ICP // 10} " in call(net.game_state, "getMinimumMainerTopUp", query=True)
    memo = bound_memo(net.mainers["buyers"].address)
    first, second = (transfer(net.account, amount, BUYER, memo=memo) for amount in (ICP // 10 - 1, ICP // 100))
    refused(top_up(net, "buyers", BUYER, first), "below the minimum of 10000000 e8s")
    refused(top_up_any(net, "buyers", STRANGER, first), "below the minimum of 10000000 e8s")
    ok(top_up(net, "buyers", ADMIN, first, "completeTopUpCyclesForMainerAgentAdmin", BUYER))
    refused(top_up(net, "buyers", BUYER, first), ALREADY_REDEEMED)

    refused(call(net.game_state, "setMinimumMainerTopUpAdmin", "(0 : nat)", SELLER), "Unauthorized")
    set_minimum_top_up(net, ICP // 100)
    upgrade(net)
    assert f"Ok = {ICP // 100} " in call(net.game_state, "getMinimumMainerTopUp", query=True)
    ok(top_up_any(net, "buyers", STRANGER, second))
    set_minimum_top_up(net, ICP // 10)


def test__buy_cycles(net: SimpleNamespace) -> None:
    """Dapps such as Play the Chain let GameState pull their ICP. That still works, and pays for the cycles only."""
    recipient = f'variant {{ Canister = principal "{net.creator}" }}'
    ok(call(net.game_state, "addCyclesRecipientAdmin", f'(record {{ recipient = {recipient}; name = "test" }})'))
    approve(net.game_state, ICP // 10 + FEE, BUYER)
    answer = ok(call(net.game_state, "buyCycles", f"(record {{ recipient = {recipient}; amountE8s = {ICP // 10} : nat; fromSubaccount = null }})", BUYER))
    block = int(re.search(r"paymentTransactionBlockId = (\d+)", answer).group(1))
    refused(top_up(net, "buyers", BUYER, block), "Transaction didn't go to Protocol's address")


def test__funnai_top_up(net: SimpleNamespace) -> None:
    """A FUNNAI top-up is a burn, so a transfer to GameState, the minting account."""
    ledger = funnai_ledger(net.game_state, [net.ids[BUYER], net.ids[SELLER]])
    method = "topUpCyclesForMainerAgentWithFunnai"

    refused(top_up(net, "buyers", BUYER, transfer(net.account, ICP, SELLER, ledger=ledger), method), "Payment verification failed")
    approve(net.ids[STRANGER], 10 * ICP, BUYER, ledger)
    refused(top_up(net, "buyers", BUYER, pull(net.ids[BUYER], net.account, ICP, STRANGER, "null", ledger), method), "Payment verification failed")
    ok(top_up(net, "buyers", BUYER, transfer(net.account, ICP, BUYER, ledger=ledger), method))


# mAIner creation and upgrades


ADMIN_CYCLES = 2_000_000_000_000


@pytest.mark.parametrize("method", ["health", "createCanister"])
def test__a_paid_mainer_is_created_once(net: SimpleNamespace, stub: None, method: str) -> None:
    use_stub_as_share_service(net)
    (timestamp,) = timestamps(ok(create_mainer(net, BUYER, transfer(net.account, ICP, BUYER))))
    with held(net, method, lambda: spin_up(net, BUYER, timestamp)) as running:
        for status in ("Paid", "ControllerCreationInProgress"):
            refused(spin_up(net, BUYER, timestamp, status), CREATING)
        refused(creation(net, "completeMainerSetupForUserAdmin", BUYER, timestamp, ADMIN, cycles=ADMIN_CYCLES), CREATING)
        assert not running.done()
    assert "Running" in ok(running.result())

    refused(spin_up(net, BUYER, timestamp), "InvalidId")
    refused(spin_up(net, BUYER, timestamp, "ControllerCreationInProgress"), "InvalidId")
    refused(creation(net, "completeMainerSetupForUserAdmin", BUYER, timestamp, ADMIN, cycles=ADMIN_CYCLES), "InvalidId")
    assert created(net) == 1
    assert timestamps(mainers_of(net, BUYER)).count(timestamp) == 1


def test__a_failed_creation_can_be_retried(net: SimpleNamespace, stub: None) -> None:
    """By the owner and by an admin. The second failure is in GameState's own code, after a wait."""
    use_stub_as_share_service(net)
    for retry in (
        lambda t: spin_up(net, BUYER, t, "ControllerCreationInProgress"),
        lambda t: creation(net, "completeMainerSetupForUserAdmin", BUYER, t, ADMIN, cycles=ADMIN_CYCLES),
    ):
        before = created(net)
        (timestamp,) = timestamps(ok(create_mainer(net, BUYER, transfer(net.account, ICP, BUYER))))
        call(net.creator, "refuseCreation", "(true)")
        refused(spin_up(net, BUYER, timestamp), "stopped halfway")
        call(net.creator, "refuseCreation", "(false)")
        with pytest.raises(AssertionError, match="Not enough cycles"):
            creation(net, "completeMainerSetupForUserAdmin", BUYER, timestamp, ADMIN, cycles=1)
        assert "Running" in ok(retry(timestamp))
        assert created(net) == before + 1
        assert timestamps(mainers_of(net, BUYER)).count(timestamp) == 1


def test__an_admin_creates_a_mainer(net: SimpleNamespace, stub: None) -> None:
    """The new owner can't start the creation again while it runs"""
    use_stub_as_share_service(net)
    known = timestamps(mainers_of(net, STRANGER))
    method = "spinUpMainerControllerCanisterForUserAdmin"
    with held(net, "createCanister", lambda: creation(net, method, STRANGER, 0, ADMIN, cycles=ADMIN_CYCLES)) as running:
        (timestamp,) = set(timestamps(mainers_of(net, STRANGER))) - set(known)
        refused(spin_up(net, STRANGER, timestamp, "ControllerCreationInProgress"), CREATING)
    assert "Running" in ok(running.result())
    assert created(net) == 1
    assert timestamps(mainers_of(net, STRANGER)).count(timestamp) == 1


@pytest.mark.parametrize(
    ("method", "seller", "buyer"),
    [("upgradeMainerControllerAdmin", BUYER, STRANGER), ("reinstallMainerControllerAdmin", STRANGER, BUYER)],
)
def test__a_sale_during_an_upgrade_stands(net: SimpleNamespace, stub: None, method: str, seller: str, buyer: str) -> None:
    """Also when the mAInerCreator reports the owner that it got at the start"""
    use_stub_as_share_service(net)
    mainer = net.mainers["traded"]
    assert owns(net, "traded", seller)
    ok(call(net.game_state, "setMarketplaceOpenAdmin", "(true)"))
    ok(list_mainer(net, "traded", seller))
    ok(reserve(net, "traded", buyer))
    approve(net.game_state, PRICE + FEE, buyer)

    with held(net, "health", lambda: call(net.game_state, method, f'(record {{ canisterAddress = "{mainer.address}" }})')) as running:
        ok(purchase(net, "traded", buyer))
        assert not running.done()
    assert "in Progress" in ok(running.result())
    assert owns(net, "traded", buyer) and not owns(net, "traded", seller)

    report = mainer_fields(mainer.address, net.ids[seller], mainer.timestamp)
    answer = ok(call(net.game_state, "addMainerAgentCanister", f"(record {{ {report} }})", net.registrar))
    assert "Running" in answer and f'ownedBy = principal "{net.ids[buyer]}"' in answer
    assert owns(net, "traded", buyer) and not owns(net, "traded", seller)
    assert mainers_of(net, buyer).count(mainer.address) == 1
    ok(call(net.game_state, "setMarketplaceOpenAdmin", "(false)"))


# What a buyer needs for a reservation


CHECK_SECONDS = 30  # how often GameState looks whether the buyer still has the ICP


def fund(net: SimpleNamespace, name: str, amount: int) -> None:
    net.ids[name] = new_identity(name)
    transfer(account(net.ids[name]), amount, ADMIN)


def test__a_reservation_needs_the_price(net: SimpleNamespace, stub: None) -> None:
    """The price and two ledger fees are enough. The approval and the payment of that ICP don't end the reservation."""
    buyer = "pay-exact"
    ok(call(net.game_state, "setMarketplaceOpenAdmin", "(true)"))
    ok(list_mainer(net, "sellers"))
    fund(net, buyer, PRICE + 2 * FEE - 1)
    refused(reserve(net, "sellers", buyer), "two ledger fees")
    assert is_listed(net, "sellers") and not is_reserved(net, "sellers")

    fund(net, buyer, 1)
    ok(reserve(net, "sellers", buyer))
    approve(net.game_state, PRICE + FEE, buyer)
    time.sleep(CHECK_SECONDS + 5)
    assert is_reserved(net, "sellers")
    with held(net, "assignAdminRoleOnMainerCanister", lambda: purchase(net, "sellers", buyer)) as running:
        assert balance(net.ids[buyer]) == 0
        time.sleep(CHECK_SECONDS + 5)
        assert is_reserved(net, "sellers") and not running.done()
    ok(running.result())
    assert owns(net, "sellers", buyer) and not owns(net, "sellers", SELLER)


def test__reservations_without_a_purchase(net: SimpleNamespace, stub: None) -> None:
    """One ends early when the ICP is gone, and an account gets three of them per hour"""
    buyer, limit = "pay-undecided", "without buying them"
    ok(list_mainer(net, "sellers", "pay-exact"))
    ok(list_mainer(net, "buyers", BUYER))
    fund(net, buyer, PRICE + 2 * FEE)
    ok(reserve(net, "sellers", buyer))
    transfer(account(net.ids[SELLER]), PRICE, buyer)
    wait_until(lambda: not is_reserved(net, "sellers"), CHECK_SECONDS + 15)
    assert is_listed(net, "sellers")

    fund(net, buyer, 5 * PRICE)
    ok(reserve(net, "sellers", buyer))
    ok(cancel_reservation(net, "sellers", buyer))
    ok(reserve(net, "sellers", buyer))
    approve(net.game_state, PRICE + FEE, buyer)
    ok(purchase(net, "sellers", buyer))  # does not count

    ok(reserve(net, "buyers", buyer))
    ok(cancel_reservation(net, "buyers", buyer))
    refused(reserve(net, "buyers", buyer), limit)
    assert is_listed(net, "buyers")
    ok(reserve(net, "buyers", STRANGER))
    ok(cancel_reservation(net, "buyers", STRANGER))
    ok(call(net.game_state, "setMarketplaceOpenAdmin", "(false)"))
