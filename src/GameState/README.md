# Build, Deploy and Verify

```bash
# Build wasm with Docker (reproducible build)
# The base image is shared across all canisters. Once built, it can be reused.
make docker-build-base
make docker-build-wasm

# Deploy the pre-built wasm
# Note: Post-SNS, this step is replaced with SNS governed deployment.
dfx canister --network $NETWORK stop game_state_canister
dfx canister --network $NETWORK snapshot create game_state_canister
dfx canister install --wasm out/game_state_canister.wasm \
    --network $NETWORK --mode upgrade --wasm-memory-persistence keep \
    game_state_canister
dfx canister --network $NETWORK start game_state_canister

# Verify the deployed wasm matches the Docker build
make docker-verify-wasm VERIFY_NETWORK=$NETWORK
```

# Available Makefile targets

```bash
make help
```

See also instructions in `PoAIW/README.md`

```bash
# Run these commands from the folder: funnAI

# ----------------------------------------
# mAIner of type Own
dfx canister call game_state_canister createUserMainerAgent '(record { paymentTransactionBlockId = 11; mainerConfig = record { mainerAgentCanisterType = variant {Own}; selectedLLM = opt variant {Qwen2_5_500M}; }; })'

### Copy the output from above command as the argument for next command
dfx canister call game_state_canister spinUpMainerControllerCanister '(record { status = variant { Paid }; canisterType = variant { MainerAgent = variant { Own } }; ownedBy = principal "cda4n-7jjpo-s4eus-yjvy7-o6qjc-vrueo-xd2hh-lh5v2-k7fpf-hwu5o-yqe"; creationTimestamp = 1_745_075_669_143_980_013 : nat64; createdBy = principal "cda4n-7jjpo-s4eus-yjvy7-o6qjc-vrueo-xd2hh-lh5v2-k7fpf-hwu5o-yqe"; mainerConfig = record { selectedLLM = opt variant { Qwen2_5_500M }; mainerAgentCanisterType = variant { Own };  }; address = "";  } )'

### Copy the output from above command as the argument for next command
dfx canister call game_state_canister setUpMainerLlmCanister '(record { status = variant { ControllerCreated }; canisterType = variant { MainerAgent = variant { Own } }; ownedBy = principal "cda4n-7jjpo-s4eus-yjvy7-o6qjc-vrueo-xd2hh-lh5v2-k7fpf-hwu5o-yqe"; creationTimestamp = 1_745_075_669_143_980_013 : nat64;  createdBy = principal "be2us-64aaa-aaaaa-qaabq-cai";       mainerConfig = record { selectedLLM = opt variant { Qwen2_5_500M }; mainerAgentCanisterType = variant { Own }; }; address = "cuj6u-c4aaa-aaaaa-qaajq-cai"; } )'

### To add another LLM, call this method with same argument
dfx canister call game_state_canister addLlmCanisterToMainer '(record { status = variant { ControllerCreated }; canisterType = variant { MainerAgent = variant { Own } }; ownedBy = principal "cda4n-7jjpo-s4eus-yjvy7-o6qjc-vrueo-xd2hh-lh5v2-k7fpf-hwu5o-yqe"; creationTimestamp = 1_745_075_669_143_980_013 : nat64;  createdBy = principal "be2us-64aaa-aaaaa-qaabq-cai";       mainerConfig = record { selectedLLM = opt variant { Qwen2_5_500M }; mainerAgentCanisterType = variant { Own }; }; address = "cuj6u-c4aaa-aaaaa-qaajq-cai"; } )'

# ----------------------------------------
# mAIner of type ShareService
# Only a controller can make these calls when the mainerAgentCanisterType = variant {ShareService}
# - No payment is due, so set paymentTransactionBlockId = 0
dfx canister call game_state_canister createUserMainerAgent '(record { paymentTransactionBlockId = 0; mainerConfig = record { mainerAgentCanisterType = variant {ShareService}; selectedLLM = opt variant {Qwen2_5_500M}; }; })'

### Copy the output from above command as the argument for next command
dfx canister call game_state_canister spinUpMainerControllerCanister '(record { status = variant { Paid }; canisterType = variant { MainerAgent = variant { ShareService } }; ownedBy = principal "cda4n-7jjpo-s4eus-yjvy7-o6qjc-vrueo-xd2hh-lh5v2-k7fpf-hwu5o-yqe"; creationTimestamp = 1_745_075_669_143_980_013 : nat64; createdBy = principal "cda4n-7jjpo-s4eus-yjvy7-o6qjc-vrueo-xd2hh-lh5v2-k7fpf-hwu5o-yqe"; mainerConfig = record { selectedLLM = opt variant { Qwen2_5_500M }; mainerAgentCanisterType = variant { ShareService };  }; address = "";  } )'

### Copy the output from above command as the argument for next command
dfx canister call game_state_canister setUpMainerLlmCanister '(record { status = variant { ControllerCreated }; canisterType = variant { MainerAgent = variant { ShareService } }; ownedBy = principal "cda4n-7jjpo-s4eus-yjvy7-o6qjc-vrueo-xd2hh-lh5v2-k7fpf-hwu5o-yqe"; creationTimestamp = 1_745_075_669_143_980_013 : nat64;  createdBy = principal "be2us-64aaa-aaaaa-qaabq-cai";       mainerConfig = record { selectedLLM = opt variant { Qwen2_5_500M }; mainerAgentCanisterType = variant { ShareService }; }; address = "cuj6u-c4aaa-aaaaa-qaajq-cai"; } )'

### To add another LLM, call this method with same argument
dfx canister call game_state_canister addLlmCanisterToMainer '(record { status = variant { ControllerCreated }; canisterType = variant { MainerAgent = variant { ShareService } }; ownedBy = principal "cda4n-7jjpo-s4eus-yjvy7-o6qjc-vrueo-xd2hh-lh5v2-k7fpf-hwu5o-yqe"; creationTimestamp = 1_745_075_669_143_980_013 : nat64;  createdBy = principal "be2us-64aaa-aaaaa-qaabq-cai";       mainerConfig = record { selectedLLM = opt variant { Qwen2_5_500M }; mainerAgentCanisterType = variant { ShareService }; }; address = "cuj6u-c4aaa-aaaaa-qaajq-cai"; } )'

# ----------------------------------------
# mAIner of type ShareAgent

## Register ShareService if not done yet
## NOTE: When deploying with the scripts described in funnAI/README.md, this is already done...
# dfx canister call game_state_canister addOfficialCanister "(record { address = \"aax3a-h4aaa-aaaaa-qaahq-cai\"; canisterType = variant {MainerAgent = variant {ShareService}}; })"

## Create ShareAgent
dfx canister call game_state_canister createUserMainerAgent '(record { paymentTransactionBlockId = 12; mainerConfig = record { mainerAgentCanisterType = variant {ShareAgent}; selectedLLM = null; }; })'

### Copy the output from above command as the argument for next command
dfx canister call game_state_canister spinUpMainerControllerCanister '(record {status = variant { Paid }; canisterType = variant { MainerAgent = variant { ShareAgent } }; ownedBy = principal "cda4n-7jjpo-s4eus-yjvy7-o6qjc-vrueo-xd2hh-lh5v2-k7fpf-hwu5o-yqe"; creationTimestamp = 1_745_076_185_351_556_204 : nat64; createdBy = principal "cda4n-7jjpo-s4eus-yjvy7-o6qjc-vrueo-xd2hh-lh5v2-k7fpf-hwu5o-yqe"; mainerConfig = record {       selectedLLM = null; mainerAgentCanisterType = variant { ShareAgent }; }; address = ""; } )'

## Fix issues
#
# Modify this, or use the parametrized version shown directly below
#
dfx canister call game_state_canister spinUpMainerControllerCanisterForUserAdmin '(record {        status = variant { Paid };        canisterType = variant { MainerAgent = variant { ShareAgent } };        ownedBy = principal "qhvia-unzwx-ewoal-5yepy-o577x-fc4dc-qzqm3-zqirv-j3icu-3h5jj-oqe";        creationTimestamp = 1_751_064_920_866_195_118 : nat64;        createdBy = principal "cda4n-7jjpo-s4eus-yjvy7-o6qjc-vrueo-xd2hh-lh5v2-k7fpf-hwu5o-yqe";        mainerConfig = record {          selectedLLM = null;          subnetLlm = "";          mainerAgentCanisterType = variant { ShareAgent };          cyclesForMainer = 17_185_500_000_000 : nat;          subnetCtrl = "snjp4-xlbw4-mnbog-ddwy6-6ckfd-2w5a2-eipqo-7l436-pxqkh-l6fuv-vae";        };        subnet = "";        address = "";      } )' --network $NETWORK
#
# Parametrized version of spinUpMainerControllerCanisterForUserAdmin call
#
# set the subnet where ShareAgent controllers are deployed
SUBNET=snjp4-xlbw4-mnbog-ddwy6-6ckfd-2w5a2-eipqo-7l436-pxqkh-l6fuv-vae  # prd
SUBNET=yinp6-35cfo-wgcd2-oc4ty-2kqpf-t4dul-rfk33-fsq3r-mfmua-m2ngh-jqe  # testing
SUBNET=qdvhd-os4o2-zzrdw-xrcv4-gljou-eztdp-bj326-e6jgr-tkhuc-ql6v2-yqe  # demo & development
# set the owner of the ShareAgent -> Use IConfucius for testing
OWNER=xijdk-rtoet-smgxl-a4apd-ahchq-bslha-ope4a-zlpaw-ldxat-prh6f-jqe   # IConfucius on prd         (https://funnai.onicai.com)
OWNER=xzgcn-xbt3r-nhvsl-52jlc-nl5dc-zxkbo-2ghyc-z72s5-htxbe-se35n-jqe   # IConfucius on testing     (https://6twm3-uqaaa-aaaam-qd2xa-cai.icp0.io)
OWNER=krkm3-yt4kk-ysww5-csra3-qp4an-slxy5-x2o7r-3txbe-vrr76-hle55-2ae   # IConfucius on demo        (https://l556b-uaaaa-aaaai-q3xta-cai.icp0.io)
OWNER=uim2h-2cvtu-oe76k-3mpof-t7nfe-nfr2j-ren66-as6pd-z45pc-rduv2-7ae   # IConfucius on development (https://zlbtt-2yaaa-aaaak-qufwa-cai.icp0.io)
# set the creator -> Use our admin identities for testing
CREATOR=cda4n-7jjpo-s4eus-yjvy7-o6qjc-vrueo-xd2hh-lh5v2-k7fpf-hwu5o-yqe # DEV2
CREATOR=chfec-vmrjj-vsmhw-uiolc-dpldl-ujifg-k6aph-pwccq-jfwii-nezv4-2ae # DEV1
#
# Cycles to send to the mAIner during creation (sent by gamestate)
CYCLES=2_000_000_000_000
### Create a new mAIner for a user (Monitor logs of both GameState & mAInerCreator to ensure it all works)
dfx canister call game_state_canister spinUpMainerControllerCanisterForUserAdmin '(record {        status = variant { Paid };        canisterType = variant { MainerAgent = variant { ShareAgent } };        ownedBy = principal "'$OWNER'";        creationTimestamp = 1_751_064_920_866_195_118 : nat64;        createdBy = principal "'$CREATOR'";        mainerConfig = record {          selectedLLM = null;          subnetLlm = "";          mainerAgentCanisterType = variant { ShareAgent };          cyclesForMainer = '$CYCLES' : nat;          subnetCtrl = "'$SUBNET'";        };        subnet = "";        address = "";      } )' --network $NETWORK

### Finish the setup of a user's mAIner that had an issue (get the mAIner entry to fix as parameter for the call, especially the creationTimestamp which is used as identifier for the mAIner entry)
### This is always on prd -> Make sure to replace the ownedBy & createdBy before running it
dfx canister call game_state_canister completeMainerSetupForUserAdmin '(record {        status = variant { Paid };        canisterType = variant { MainerAgent = variant { ShareAgent } };        ownedBy = principal "kpxiy-zhtf2-dbvq6-pwk7l-rm6nz-24mmb-qojc6-fgxs6-653ef-w5lqf-dae";        creationTimestamp = 1_756_472_106_967_051_969 : nat64;        createdBy = principal "cda4n-7jjpo-s4eus-yjvy7-o6qjc-vrueo-xd2hh-lh5v2-k7fpf-hwu5o-yqe";        mainerConfig = record {          selectedLLM = null;          subnetLlm = "";          mainerAgentCanisterType = variant { ShareAgent };          cyclesForMainer = 39_985_500_000_000 : nat;          subnetCtrl = "snjp4-xlbw4-mnbog-ddwy6-6ckfd-2w5a2-eipqo-7l436-pxqkh-l6fuv-vae";        };        subnet = "";        address = "";      } )' --network $NETWORK

## Topup issue
TRANSACTIONINDEX=31456220
MAINERADDRESS=2calm-zyaaa-aaaam-qeooq-cai
OWNER=xzgcn-xbt3r-nhvsl-52jlc-nl5dc-zxkbo-2ghyc-z72s5-htxbe-se35n-jqe
dfx canister call game_state_canister completeTopUpCyclesForMainerAgentAdmin '(record { paymentTransactionBlockId = '$TRANSACTIONINDEX'; mainerAgent = record {        status = variant { Running };        canisterType = variant { MainerAgent = variant { ShareAgent } };        ownedBy = principal "'$OWNER'";        creationTimestamp = 1_756_472_106_967_051_969 : nat64;        createdBy = principal "cda4n-7jjpo-s4eus-yjvy7-o6qjc-vrueo-xd2hh-lh5v2-k7fpf-hwu5o-yqe";        mainerConfig = record {          selectedLLM = null;          subnetLlm = "";          mainerAgentCanisterType = variant { ShareAgent };          cyclesForMainer = 39_985_500_000_000 : nat;          subnetCtrl = "snjp4-xlbw4-mnbog-ddwy6-6ckfd-2w5a2-eipqo-7l436-pxqkh-l6fuv-vae";        };        subnet = "";        address = "'$MAINERADDRESS'";      }; } )' --network $NETWORK
# ----------------------------------------

## Derive new mAIner wasm hash
dfx canister call game_state_canister deriveNewMainerAgentCanisterWasmHashAdmin '(record {address = "canister id of new mAIner"; textNote = "Info on update"; } )'
e.g.
dfx canister call game_state_canister deriveNewMainerAgentCanisterWasmHashAdmin '(record {address = "dmalx-m4aaa-aaaaa-qaanq-cai"; textNote = "After new addCycle function"; } )'
Response:
(
  variant {
    Ok = record {
      creationTimestamp = 1_747_586_744_041_181_103 : nat64;
      wasmHash = blob "\f5\d5\ab\57\f4\be\2d\c1\b2\1e\eb\51\02\1f\95\74\1f\3f\72\39\c5\c9\31\b1\e9\15\7d\73\4c\fc\8e\d8";
      createdBy = principal "cda4n-7jjpo-s4eus-yjvy7-o6qjc-vrueo-xd2hh-lh5v2-k7fpf-hwu5o-yqe";
      textNote = "After new addCycle function";
      version = 1 : nat;
    }
  },
)

# ----------------------------------------

## Add Unlocked mAIner
dfx canister call game_state_canister unlockUserMainerAgent '(record { paymentTransactionBlockId = 0;  owner = opt principal "fmx2v-tpf3n-ihkag-gag34-oknfv-tbujq-ke4oe-r42z2-lwclp-fnff3-bqe"; mainerConfig = record { mainerAgentCanisterType = variant {ShareAgent}; selectedLLM = null; cyclesForMainer = 0; subnetCtrl = ""; subnetLlm = ""; }; })' --network $NETWORK

dfx canister call game_state_canister getMainerAgentCanistersAdmin --network $NETWORK

dfx canister call game_state_canister getMainerAgentCanistersForUserAdmin '"dno55-cf4cu-q2wwf-udihm-tq4ul-76yti-ywaee-khuyf-urcfy-r2vcz-hae"' --network $NETWORK --output json

dfx canister call game_state_canister getNumMainerAgentCanistersForUserAdmin '"dno55-cf4cu-q2wwf-udihm-tq4ul-76yti-ywaee-khuyf-urcfy-r2vcz-hae"' --network $NETWORK

## Set price of mAIner
### ShareAgent
dfx canister call game_state_canister setIcpForShareAgentAdmin '10' --network $NETWORK
dfx canister call game_state_canister getPriceForShareAgent --network $NETWORK
#### whitelist
dfx canister call game_state_canister setIcpForWhitelistShareAgentAdmin '5' --network $NETWORK
dfx canister call game_state_canister getWhitelistPriceForShareAgent --network $NETWORK

### Own
dfx canister call game_state_canister setIcpForOwnMainerAdmin '1000' --network $NETWORK
dfx canister call game_state_canister getPriceForOwnMainer --network $NETWORK
#### whitelist
dfx canister call game_state_canister setIcpForWhitelistOwnMainerAdmin '500' --network $NETWORK
dfx canister call game_state_canister getWhitelistPriceForOwnMainer --network $NETWORK

## Set limit how many mAIners may be created
### Buffer
dfx canister call game_state_canister getBufferMainerCreation --network $NETWORK
dfx canister call game_state_canister setBufferMainerCreation '100' --network $NETWORK
### ShareAgent
dfx canister call game_state_canister getNumberMainerAgentsAdmin '(record { mainerType = variant {ShareAgent}; })' --network $NETWORK
dfx canister call game_state_canister getLimitForCreatingMainerAdmin '(record { mainerType = variant {ShareAgent}; })' --network $NETWORK
dfx canister call game_state_canister setLimitForCreatingMainerAdmin '(record { mainerType = variant {ShareAgent}; newLimit = 697 })' --network $NETWORK
dfx canister call game_state_canister shouldCreatingMainersBeStopped '(record { mainerType = variant {ShareAgent}; })' --network $NETWORK
### Own
dfx canister call game_state_canister getNumberMainerAgentsAdmin '(record { mainerType = variant {Own}; })' --network $NETWORK
dfx canister call game_state_canister getLimitForCreatingMainerAdmin '(record { mainerType = variant {Own}; })' --network $NETWORK
dfx canister call game_state_canister setLimitForCreatingMainerAdmin '(record { mainerType = variant {Own}; newLimit = 0 })' --network $NETWORK
dfx canister call game_state_canister shouldCreatingMainersBeStopped '(record { mainerType = variant {Own}; })' --network $NETWORK

## Update whitelist flags
### whitelist phase active
dfx canister call game_state_canister toggleWhitelistPhaseActiveFlagAdmin --network $NETWORK
dfx canister call game_state_canister getIsWhitelistPhaseActive --network $NETWORK
### whitelist mAIner creation (sale)
dfx canister call game_state_canister togglePauseWhitelistMainerCreationFlagAdmin --network $NETWORK
dfx canister call game_state_canister getPauseWhitelistMainerCreationFlag --network $NETWORK

## Update protocol flag
dfx canister call game_state_canister togglePauseProtocolFlagAdmin --network $NETWORK
dfx canister call game_state_canister getPauseProtocolFlag --network $NETWORK

## Cycles security buffer
### in trillion cycles
dfx canister call game_state_canister setProtocolCyclesBalanceBuffer '500' --network $NETWORK
dfx canister call game_state_canister getProtocolCyclesBalanceBuffer --network $NETWORK
```

## Treasury
```bash
# same treasury for all stages
dfx canister call game_state_canister setTreasuryCanisterId '"qbhxa-ziaaa-aaaaa-qbqza-cai"' --network $NETWORK
dfx canister call game_state_canister getTreasuryCanisterId --network $NETWORK

dfx canister call game_state_canister toggleDisburseFundsToTreasuryFlagAdmin --network $NETWORK
dfx canister call game_state_canister getDisburseFundsToTreasuryFlag --network $NETWORK
```

# Marketplace switch

While the marketplace is closed, GameState refuses new listings, reservations and purchases, before it takes any ICP. Cancelling a listing or a reservation still works. It is closed after a fresh install, and after the first upgrade to a version that has the switch; later upgrades keep the value.

```bash
dfx canister call game_state_canister getMarketplaceOpenFlag --network $NETWORK
dfx canister call game_state_canister setMarketplaceOpenAdmin '(false)' --network $NETWORK   # close
dfx canister call game_state_canister setMarketplaceOpenAdmin '(true)' --network $NETWORK    # open
```

# Top-up scenarios

GameState exposes two top-up endpoints:

- `topUpCyclesForMainerAgent` — owner-gated; only the mAIner's owner may call.
- `topUpCyclesForAnyMainerAgent` — ungated; any authenticated caller may call.

The **ungated** endpoint requires the ICP payment to include an ICRC-1 memo blob whose first byte is `0xAD` (the `MEMO_PAYMENT` marker) followed by the raw principal bytes of the target mAIner. Without this binding, the redeem is rejected. This prevents an attacker from front-running a third-party's transfer and redirecting the cycles to a different mAIner.

Both endpoints accept only a direct transfer: a payment that a spender pulled with `icrc2_transfer_from` is refused. The **gated** endpoint, and the creation of a mAIner, also require that the payment came from the caller's main account (no subaccount). On the ungated endpoint anyone may have paid, because the memo names the mAIner. So a payment made by one principal and redeemed by another, as `funnAI/scripts/official_topup.sh` does, goes through the ungated endpoint with a bound memo.

Errors that reject a memo include the offending block ID and target mAIner address, e.g. `Memo of payment block 12345 doesn't bind to target mAIner xxxxx-cai`.

## Rollout phases

The change rolls out in three phases:

- **Phase 1 — GameState upgraded, frontend not yet upgraded.** The new canister code is live: ungated `topUpCyclesForAnyMainerAgent` strictly requires the bound memo; gated `topUpCyclesForMainerAgent` accepts both the bound memo and the legacy 1-byte memo `[0xAD]`. The deployed frontend is still the old version, so it sends the legacy memo — that's fine because the gated endpoint dual-accepts.
- **Phase 2 — Frontend upgraded; migration window.** The new frontend is deployed and now sends the bound memo. Cached browsers may still have the old frontend, so the gated endpoint continues to dual-accept. This window stays open until legacy memo usage drops to ~zero (target ≥30 days, monitor `D.print` logs).
- **Phase 3 — Legacy memo turned off in GameState.** The gated endpoint is flipped to require the bound memo too (`verifyIncomingPayment` then checks the memo of every `#MainerTopUp`, not only when `payer` is null; the payer check stays). Any cached frontend still sending the legacy memo will see `Err(Other("Memo of payment block <BLOCK> is missing or invalid for target mAIner <ADDRESS>"))` and need to refresh.

## Scenarios

| # | Scenario | Endpoint | Phase 1 (canister upgraded, old FE) | Phase 2 (new FE, dual-accept window) | Phase 3 (legacy off) |
| - | -------- | -------- | ----------------------------------- | ------------------------------------ | -------------------- |
| 1 | Owner tops up their own mAIner with the bound memo (manually via dfx in Phase 1; via UI from Phase 2 onward) | `topUpCyclesForMainerAgent` | `Ok` | `Ok` | `Ok` |
| 2 | Owner tops up their own mAIner with the legacy memo `[0xAD]` (deployed frontend in Phase 1; cached old frontend in Phase 2) | `topUpCyclesForMainerAgent` | `Ok` | `Ok` | `Err(Other("Memo of payment block <BLOCK> is missing or invalid for target mAIner <ADDRESS>"))` |
| 3 | Anyone tops up someone else's mAIner with the bound memo (gift) | `topUpCyclesForAnyMainerAgent` | `Ok` | `Ok` | `Ok` |
| 4 | Replay: same `paymentTransactionBlockId` redeemed twice | either | second call → `Err(Other("Already redeemd this transaction block"))` | same | same |
| 5 | Front-run: attacker redeems a third-party's block to a different mAIner | `topUpCyclesForAnyMainerAgent` | `Err(Other("Memo of payment block <BLOCK> doesn't bind to target mAIner <ADDRESS>"))` | same | same |
| 6 | Missing or invalid memo on ungated endpoint | `topUpCyclesForAnyMainerAgent` | `Err(Other("Memo of payment block <BLOCK> is missing or invalid for target mAIner <ADDRESS>"))` | same | same |
| 7 | Anonymous caller | either | `Err(Unauthorized)` | same | same |
| 8 | Payment pulled by a spender | either | `Err(Other("Payment verification failed: Payment must be sent by the payer with icrc1_transfer or transfer, not pulled with icrc2_transfer_from"))` | same | same |
| 9 | Payment from an account other than the caller's main account | `topUpCyclesForMainerAgent` | `Err(Other("Payment verification failed: Payment was not sent from the main account of the payer"))` | same | same |

## Testing

Tests are split by which entry point they exercise:

- **Gated endpoint (Scenarios 1 & 2):** must be tested **via the UI** — see the note in the "Positive tests" section.
- **Ungated endpoint and adversarial cases (Scenarios 3–8):** tested with `dfx` and a fresh `topup-tester` identity, as detailed below.

Source `scripts/canister_ids-$NETWORK.env` from the funnAI repo root and use `$SUBNET_0_1_GAMESTATE` in commands below.

### One-time setup

```bash
# Create a brand-new identity
dfx identity new topup-tester

TOPUP_TESTER_PRINCIPAL=$(dfx identity --identity topup-tester get-principal)
TOPUP_TESTER_ACCOUNT=$(dfx --identity topup-tester ledger account-id)
echo "topup-tester principal: $TOPUP_TESTER_PRINCIPAL"
echo "topup-tester account:   $TOPUP_TESTER_ACCOUNT"

# Fund it with 1 ICP - Just sent it from any wallet or you can also sent it 

# Export a plaintext PEM for the Python `pay_topup` helper (used in Scenarios 3, 4,
# 6, 7). dfx may have stored the identity encrypted in your OS keyring; this command
# decrypts it (you'll be prompted for the password) and writes a plaintext PEM
# alongside identity.json. It does NOT change how dfx itself uses the identity —
# dfx still reads from the keyring when --identity topup-tester is passed.
dfx identity export topup-tester > ~/.config/dfx/identity/topup-tester/identity.pem
chmod 600 ~/.config/dfx/identity/topup-tester/identity.pem

# Set the ICP ledger canister id (mainnet / testing — same canister id on every network)
ICP_LEDGER=ryjl3-tyaaa-aaaaa-aaaba-cai
```

> **The transfer step uses Python (`icp-py-core`), not `dfx`.** Rationale and the `pay_topup` helper are a few sections below ("Send the ICP via `icp-py-core`"). The redeem step still uses `dfx canister call ... topUpCyclesForAnyMainerAgent` since that argument has no blob escapes.

### Memo helper

```bash
# Requires icp-py-core in the active conda env: pip install icp-py-core
# Note: funnAI conda env has it already installed
make_memo() {
    local target="$1"
    python3 -c "
from icp_principal import Principal
target = Principal.from_str('$target')
memo = bytes([0xAD]) + target.bytes
print(''.join(f'\\\\\\\\{b:02X}' for b in memo))
"
}
# test usage:
TARGET_MAINER=xxxxxx-cai
MEMO=$(make_memo "$TARGET_MAINER")
echo $MEMO
```

### Sanity-check the memo

Before sending ICP, decode the memo bytes back to a principal and confirm they match `$TARGET_MAINER`. Catches typos, accidental shell-escaping, or wrong-target memos before any funds move.

```bash
verify_memo() {
    local memo="$1"
    python3 -c "
import re
from icp_principal import Principal
memo = r'''$memo'''
hex_bytes = re.findall(r'\\\\([0-9A-Fa-f]{2})', memo)
raw = bytes(int(b, 16) for b in hex_bytes)
print(f'marker byte:    0x{raw[0]:02X} (expected 0xAD)')
print(f'target decoded: {Principal(raw[1:]).to_str()}')
"
}

# Usage:
verify_memo "$MEMO"
# Expected output:
#   marker byte:    0xAD (expected 0xAD)
#   target decoded: <should match $TARGET_MAINER>
```

### Send the ICP via `icp-py-core` (`scripts/pay_topup.py`)

> **Why Python instead of `dfx`?** Two dfx paths were tried and both fail:
> - `dfx ledger transfer` (legacy) only accepts an 8-byte `--memo <Nat64>`, so it can't carry the bound memo at all.
> - `dfx canister call <ICP_LEDGER> icrc1_transfer "(record { ... memo = opt blob \"\AD\00...\"; ... })"` looks correct on paper, but **dfx 0.29.x mis-parses the blob hex-escape syntax** — an 11-byte memo (1 marker + 10 principal bytes) is inflated past the ICP ledger's 32-byte `MEMO_SIZE_BYTES` limit and triggers the trap `the memo field is too large`. Verified via `icp-py-core`: the same 11-byte memo is accepted (the only error is `Err(InsufficientFunds)` from the unfunded test identity), proving the encoding is what's wrong, not the memo itself.
>
> The redeem step (`dfx canister call <GameState> topUpCyclesForAnyMainerAgent ...`) works fine because its argument doesn't include a blob escape.

The transfer is implemented in `PoAIW/src/GameState/scripts/pay_topup.py`. It always uses the `topup-tester` identity (loaded from the exported plaintext PEM at `~/.config/dfx/identity/topup-tester/identity.pem`) and sends 0.1 ICP. The two arguments are the target mAIner canister id and GameState's canister id; on success it prints the ICP-ledger block index on stdout (capture-friendly).

Define a tiny shell wrapper so the scenarios stay short — paste this once at the top of your testing session:

```bash
# Resolve the script path relative to the PoAIW repo root (PoAIW is a
# separate git repo nested inside funnAI/, so git rev-parse from anywhere
# under PoAIW returns the PoAIW directory). Works from any subdirectory
# inside PoAIW, including PoAIW/src/GameState/ where you'll likely be running.
PAY_TOPUP_PY="$(git rev-parse --show-toplevel)/src/GameState/scripts/pay_topup.py"
pay_topup() { python3 "$PAY_TOPUP_PY" "$1" "$SUBNET_0_1_GAMESTATE"; }

# Sanity check
BLOCK=$(pay_topup "$TARGET_MAINER")
echo "Block index: $BLOCK"
```

---

## Positive tests (these should all succeed)

These exercise the legitimate flows and confirm the new memo-binding logic doesn't regress them.

> **Note on the gated endpoint (Scenarios 1 & 2):** these must be tested **through the UI**, not via `dfx`. The gated `topUpCyclesForMainerAgent` requires (a) the caller to be the mAIner owner and (b) a full `OfficialMainerAgentCanister` record passed as `mainerAgent` — the frontend already has both, but constructing the record by hand in `dfx` is impractical. The legacy-vs-bound memo behavior is the responsibility of the deployed frontend version, so the UI is what we want to exercise.

### Scenario 1 — Owner tops up their own mAIner via gated endpoint using bound memo — test via UI once UI is upgraded

This is the happy path for the deployed **new** frontend (Phase 2 onward).

1. Open the production frontend in a **fresh** browser session (clear cache or use a private window so you definitely load the new build).
2. Log in as the owner of one of your mAIners (e.g. via Internet Identity).
3. Open the **Top up** modal for that mAIner. The target canister id shown in the modal is what the memo will bind to.
4. Choose a token (ICP, ckBTC, …), enter an amount, confirm.
5. Wait for the success toast. The mAIner's cycle balance should increase by roughly the converted amount (`dfx canister --network $NETWORK status <mAIner canister id> | grep Balance` before/after).
6. Inspect the resulting ICP-ledger block (block index visible in the success notification or the browser console). The `icrc1_memo` field must be `[0xAD] ++ <target principal bytes>` — i.e. byte 0 = `0xAD`, bytes 1..N match `Principal.toBlob(<target mAIner canister id>)`.

### Scenario 2 — Owner tops up with legacy memo (gated, Phase-1/2 dual-accept) — test via UI before UI upgrade

This validates the migration window: the **old** frontend (or a cached copy of it) keeps working until Phase 3.

1. Reproduce a session running the old frontend.
2. Log in as the owner; top up one of your mAIners through the UI.
3. **Expected (Phase 1 & Phase 2):** redeem succeeds; the resulting ledger block carries the legacy 1-byte memo `[0xAD]`.
4. **Expected (Phase 3, after the legacy switch is flipped):** the redeem fails with `Err(Other("Memo of payment block <BLOCK> is missing or invalid for target mAIner <OWN_MAINER>"))`. The user must hard-refresh to pick up the new frontend.

### Scenario 3 — `topup-tester` tops up someone else's mAIner (ungated, gift)

```bash
# 1. (Optional) sanity-check the bound memo
MEMO=$(make_memo "$TARGET_MAINER")
verify_memo "$MEMO"

# 2. Verify topup-tester has funds
dfx ledger --ic balance

# 3. Send 0.1 ICP via icp-py-core; pay_topup prints the block index on success
BLOCK=$(pay_topup "$TARGET_MAINER")
echo "Block: $BLOCK"

# 4. Redeem on the ungated endpoint
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" topUpCyclesForAnyMainerAgent \
    "(record { mainerAgentAddress = \"$TARGET_MAINER\"; paymentTransactionBlockId = $BLOCK : nat64 })"
# expect: Ok with cyclesAdded > 0 and mainerAgentAddress == TARGET_MAINER
```

---

## Adversarial tests (these should all be rejected)

These confirm the new defenses fire and the existing ones still work. Run them as `topup-tester` to simulate a third party who isn't the mAIner owner.

### Scenario 4 — Replay rejected

```bash
# Re-run any successful redeem from above with the same BLOCK
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" topUpCyclesForAnyMainerAgent \
    "(record { mainerAgentAddress = \"$TARGET\"; paymentTransactionBlockId = $BLOCK : nat64 })"
# expect: Err(Other("Already redeemd this transaction block"))
```

### Scenario 5 — Misdirection attempt rejected (ungated)

```bash
LEGIT_TARGET="$TARGET_MAINER"
ATTACKER_TARGET="xxxxx-cai"  # some other mAIner

# 1. (Optional) sanity-check the memo will bind to LEGIT_TARGET
MEMO=$(make_memo "$LEGIT_TARGET")
verify_memo "$MEMO"

# 2. Send the ICP with memo bound to LEGIT_TARGET
BLOCK=$(pay_topup "$LEGIT_TARGET")
echo "Block: $BLOCK"

# 3. Try to misdirect the redeem to ATTACKER_TARGET
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" topUpCyclesForAnyMainerAgent \
    "(record { mainerAgentAddress = \"$ATTACKER_TARGET\"; paymentTransactionBlockId = $BLOCK : nat64 })"
# expect: Err(Other("Memo of payment block <BLOCK> doesn't bind to target mAIner <ATTACKER_TARGET>"))

# 4. Redeem to the correct (memo-bound) target — succeeds
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" topUpCyclesForAnyMainerAgent \
    "(record { mainerAgentAddress = \"$LEGIT_TARGET\"; paymentTransactionBlockId = $BLOCK : nat64 })"
# expect: Ok
```

### Scenario 6 — Missing / invalid memo rejected (ungated)

`pay_topup` always sets the bound memo, so for this rejection test we use a sibling helper, `scripts/pay_topup_test_no_memo.py`, that sends the same 0.1 ICP transfer **without any memo**. Define a thin shell wrapper alongside `pay_topup`:

```bash
# Resolve relative to the PoAIW repo root (same convention as PAY_TOPUP_PY)
PAY_TOPUP_NO_MEMO_PY="$(git rev-parse --show-toplevel)/src/GameState/scripts/pay_topup_test_no_memo.py"
pay_topup_test_no_memo() { python3 "$PAY_TOPUP_NO_MEMO_PY" "$SUBNET_0_1_GAMESTATE"; }
```

Then run the scenario:

```bash
# 1. Send 0.1 ICP with NO memo; capture the block index
BLOCK=$(pay_topup_test_no_memo)
echo "Block: $BLOCK"

# 2. Try to redeem — should fail because the memo is missing
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" topUpCyclesForAnyMainerAgent \
    "(record { mainerAgentAddress = \"$TARGET_MAINER\"; paymentTransactionBlockId = $BLOCK : nat64 })"
# expect: Err(Other("Memo of payment block <BLOCK> is missing or invalid for target mAIner <TARGET_MAINER>"))
```

### Scenario 7 — Anonymous caller rejected

```bash
dfx --identity anonymous canister --ic call "$SUBNET_0_1_GAMESTATE" topUpCyclesForAnyMainerAgent \
    "(record { mainerAgentAddress = \"$TARGET_MAINER\"; paymentTransactionBlockId = $BLOCK : nat64 })"
# expect: Err(Unauthorized)
```

---

### Cleanup

```bash
dfx identity remove topup-tester
```


---

## Cycles for dApps

Any dApp can buy cycles from GameState with `buyCycles`, for a canister (`#Canister`) or for an account on the cycles ledger (`#Account`). The caller first runs `icrc2_approve` on the ICP ledger for the amount plus the 0.0001 ICP fee, then makes one call. Every check runs before the ICP is pulled, so a refused call costs nothing. The checks run again after the recipient probe.

The flow is separate from the mAIner payment paths:

1. GameState pulls the ICP with `icrc2_transfer_from` into its cycles-sales subaccount (`[0xAE] ++ 31 zero bytes`, memo `[0xAE] ++ recipient owner bytes`). The mAIner endpoints only accept payments to GameState's default account, so they can never claim this block.
2. GameState keeps `protocolOperationFeesCut` for the treasury. The rest, minus the ledger fees of the subaccount's own transfers (0.0001 ICP each, two of them when there is a cut), pays for the cycles at the CMC rate.
3. **GameState has enough cycles** (balance >= `PROTOCOL_CYCLES_BALANCE_BUFFER` + the cycles owed): it delivers from its own balance. Only after that succeeds, the cut goes to the treasury and the rest to the team.
4. **GameState is low on cycles**: the rest goes to the CMC (minted to GameState), then GameState delivers those cycles and the cut goes to the treasury.

Every transfer out of the subaccount goes straight to the CMC, the treasury or the team. Nothing passes through GameState's default account. Cycles sold this way get no bonus.

A sale that isn't fully settled (CMC step, delivery, treasury or team payment failed, or a `DISBURSE_FUNDS_TO_*` flag is off) is kept with its `lastError`. `retryCyclesSaleAdmin` finishes what is open, in that order; the CMC never mints twice for one block. A retry never delivers GameState's own cycles below the buffer; such a sale waits, or is closed. The treasury and team payments are independent. A settled sale is removed. A sale that can't be delivered (e.g. the recipient was deleted after the probe) is closed with `closeCyclesSaleAdmin`, as long as none of its ICP has left the subaccount, or the CMC sent it back: its ICP minus the ledger fees goes to the team wallet, and the sale moves to `getClosedCyclesSalesAdmin`, with the team wallet's ledger block. Every team transfer of a sale, a payout or a close, has the payment block as memo. The team refunds the payer by hand from that record (`caller`, `fromSubaccount`, `amountE8s`). Closing doesn't depend on `DISBURSE_FUNDS_TO_TEAM`. A `#Cmc` sale whose cycles were minted but can't be delivered can't be closed: its ICP is converted.

Admin endpoints (controller only):

| Endpoint                         | Effect                                                                                         | Default      |
|----------------------------------|------------------------------------------------------------------------------------------------|--------------|
| `togglePauseCyclesTopupAdmin`    | Pause switch, on top of `PAUSE_PROTOCOL`; controllers can still buy                            | paused       |
| `setCyclesRecipientAccessAdmin`  | `#Whitelist`: only enabled registry entries. `#Open`: any recipient, except disabled entries   | `#Whitelist` |
| `addCyclesRecipientAdmin`        | Add a recipient (enabled), or rename one (keeps its enabled state); refuses a mAIner           |              |
| `setCyclesRecipientEnabledAdmin` | Enable or disable a recipient; a disabled canister also blocks the accounts it owns            |              |
| `removeCyclesRecipientAdmin`     | Remove a recipient                                                                             |              |
| `getCyclesRecipientsAdmin`       | List the registry                                                                              |              |
| `setCyclesTopupLimitsAdmin`      | Amount per `buyCycles`, `0.01 ICP <= minE8s <= maxE8s <= 100 ICP`                              | 0.1 - 10 ICP |
| `refreshIcpXdrRateAdmin`         | Fetch the ICP/XDR rate from the CMC (also done by every `buyCycles`)                           |              |
| `getCyclesSalesAdmin`            | List the sales that are not fully settled                                                      |              |
| `retryCyclesSaleAdmin`           | Finish an unsettled sale: CMC step, delivery, treasury, team                                   |              |
| `closeCyclesSaleAdmin`           | Close an undelivered sale: its ICP minus ledger fees to the team wallet, for a manual refund   |              |
| `getClosedCyclesSalesAdmin`      | List the closed sales, with the team block of their ICP, for a manual refund                   |              |
| `getCyclesSalesBalanceAdmin`     | ICP balance of the cycles-sales subaccount                                                     |              |

The effective maximum is also capped so the protocol fee stays within the treasury's 10 ICP disbursement cap. `buyCycles` refuses a mAIner as recipient, also as the owner of a cycles ledger account: mAIners are topped up with `topUpCyclesForAnyMainerAgent`.

Public queries: `quoteCycles(amountE8s)` (estimated cycles, fee, limits, access, paused; `#Err` until there is a rate) and `getCyclesTopupStats()` (delivered sales only).

### Scenario 8 — Whitelisted canister, GameState's own cycles

```bash
RECIPIENT="<a canister you control>"
GS_PRINCIPAL="$SUBNET_0_1_GAMESTATE"
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" addCyclesRecipientAdmin "(record { recipient = variant { Canister = principal \"$RECIPIENT\" }; name = \"test\" })"
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" refreshIcpXdrRateAdmin
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" quoteCycles "(10_000_000 : nat)"
dfx canister --ic call ryjl3-tyaaa-aaaaa-aaaba-cai icrc2_approve "(record { spender = record { owner = principal \"$GS_PRINCIPAL\" }; amount = 10_010_000 : nat })"
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" buyCycles "(record { recipient = variant { Canister = principal \"$RECIPIENT\" }; amountE8s = 10_000_000 : nat; fromSubaccount = null })"
# expect: Ok with cyclesAdded close to the quote; the recipient's balance went up by cyclesAdded
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" getCyclesSalesAdmin
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" getCyclesSalesBalanceAdmin
# expect: no open sales and a subaccount balance of 0 (with both DISBURSE_FUNDS_TO_* flags on)
```

### Scenario 9 — GameState low on cycles: converted at the CMC

```bash
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" getProtocolCyclesBalanceBuffer
# raise the buffer above GameState's balance, run scenario 8 again, then restore the buffer
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" setProtocolCyclesBalanceBuffer "(<above the balance, in T cycles> : nat)"
# expect: Ok; GameState's own cycles balance didn't drop by cyclesAdded
```

### Scenario 10 — Cycles ledger account

```bash
OWNER="$(dfx identity get-principal)"
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" addCyclesRecipientAdmin "(record { recipient = variant { Account = record { owner = principal \"$OWNER\"; subaccount = null } }; name = \"test\" })"
dfx canister --ic call ryjl3-tyaaa-aaaaa-aaaba-cai icrc2_approve "(record { spender = record { owner = principal \"$GS_PRINCIPAL\" }; amount = 10_010_000 : nat })"
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" buyCycles "(record { recipient = variant { Account = record { owner = principal \"$OWNER\"; subaccount = null } }; amountE8s = 10_000_000 : nat; fromSubaccount = null })"
dfx cycles --ic balance
# expect: Ok, and the cycles ledger balance went up by cyclesAdded minus the cycles ledger's 100M cycles deposit fee
```

### Scenario 11 — Refused before any payment is taken

```bash
# Not whitelisted
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" buyCycles "(record { recipient = variant { Canister = principal \"<another canister>\" }; amountE8s = 10_000_000 : nat; fromSubaccount = null })"
# expect: Err(Other("Cycles recipient c:<another canister> is not whitelisted"))

# A canister id that doesn't exist (after setCyclesRecipientAccessAdmin(variant { Open }))
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" buyCycles "(record { recipient = variant { Canister = principal \"<unused canister id>\" }; amountE8s = 10_000_000 : nat; fromSubaccount = null })"
# expect: Err(Other("Canister <id> can't receive cycles: ...")), and no ICP was pulled

# Amount out of range
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" buyCycles "(record { recipient = variant { Canister = principal \"$RECIPIENT\" }; amountE8s = 1 : nat; fromSubaccount = null })"
# expect: Err(Other("The amount must be between ..."))
```

### Scenario 12 — A `buyCycles` payment can't be claimed by a mAIner top-up

```bash
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" topUpCyclesForAnyMainerAgent "(record { mainerAgentAddress = \"<a mAIner>\"; paymentTransactionBlockId = <block from scenario 8> : nat64 })"
# expect: Err(Other("Transaction didn't go to Protocol's address"))
```

### Scenario 13 — Team payout held back, then retried

```bash
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" toggleDisburseFundsToTeamFlagAdmin
# run scenario 8: Ok, cycles delivered
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" getCyclesSalesAdmin
# expect: one sale with teamPaid = false and lastError = "Disbursing to the team is off"
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" toggleDisburseFundsToTeamFlagAdmin
dfx canister --ic call "$SUBNET_0_1_GAMESTATE" retryCyclesSaleAdmin "(<block> : nat64)"
# expect: Ok with teamPaid = true; getCyclesSalesAdmin is empty again, and the team got the ICP once
```
