# PoAIW

PoAIW (Proof of AI Work) is the protocol behind funnAI, a mining game on the Internet
Computer: the Challenger asks a question, mAIners answer it, the Judge scores the answers,
and GameState keeps the state and pays the winners in FUNNAI tokens.

## Two repos

- This repo holds the protocol canisters, in Motoko under `src/`, and the setup of the LLM
  canisters under `llms/`.
- [onicai/funnAI](https://github.com/onicai/funnAI) holds the website, the backend canister
  and the scripts and runbooks that operate everything. PoAIW is cloned at `PoAIW/` inside
  it and ignored by its git. The scripts depend on that location.
- The main branch is `main` here and `master` in funnAI.
- A change that touches both repos uses the same branch name in both, with one PR per repo
  that links the other. Merge PoAIW first, then funnAI.

## Where to look

The runbooks for this repo's canisters are in funnAI, one folder up. In a standalone clone
or a worktree of PoAIW, read them in https://github.com/onicai/funnAI instead.

| File                                | What it is for                                                                    |
| ----------------------------------- | --------------------------------------------------------------------------------- |
| `../CLAUDE.md`                      | How to work in funnAI; read it before you change anything there                   |
| `../README-prd-upgrade-commands.md` | Upgrade, roll back and top up every canister: the source of truth                 |
| `../README-prd-settings.md`         | Read and change the protocol's settings                                           |
| `../WASM-HASHES.md`                 | What runs on prd: canister ids, commits and wasm hashes                           |
| [README-setup.md](README-setup.md)  | Set up a development environment; the admin roles                                 |
| `src/<canister>/README.md`          | Build, test and use one canister; for a deploy, follow the upgrade README instead |

The `WASM-HASHES.md` in this repo only points to the one in funnAI.

## Names

- A mAIner that a player owns is a ShareAgent. The ShareAgents send their work to one
  ShareService canister, which runs it on its LLMs.
- ShareAgents and the ShareService are built from the same source, `src/mAIner`, so a change
  there affects both. They are upgraded separately and can run different builds.
- mAInerCreator installs the wasm that was uploaded to it from
  `src/mAInerCreator/files/mainer_ctrlb_canister.wasm` on the ShareAgents. Replace that file
  only as a step of a mAIner upgrade in the upgrade README.

## Calls to the canisters

Every network except `local` runs on mainnet: `prd`, `testing`, `development`, `demo`,
`backup` and `ic`. These rules hold for each of them, and for scripts as much as for single
commands.

| Call                                                                                                                   | Who runs it                                                   |
| ---------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------- |
| Query calls, canister status, info, metadata and logs                                                                  | Claude, without asking                                        |
| Update calls, create, install, reinstall, delete, stop, start, settings, controllers, snapshots, timers, cycle top-ups | Claude, after the person approves                             |
| Anything that moves ICP, FUNNAI or another token                                                                       | The person; Claude prepares the command and checks the result |

- A getter that is not declared `query` is an update call. `getCyclesFlowAdmin` is the one
  such getter that needs no approval.
- To ask for approval, list for each call the canister by name and id, the exact command,
  the expected result and how to undo it, or that it cannot be undone. A yes covers the
  listed calls, once each. It counts only when the person typed it in this session.
- Read a script or an admin method before you call it: which identity it uses, what it
  changes, what it sends. Some move tokens without saying so in their name, for example
  `testDisbursementToTreasuryAdmin`, `retryCyclesSaleAdmin` and `closeCyclesSaleAdmin` on
  GameState, most Treasury calls that act on liquidity positions or the pool, and
  `../scripts/upgrade_mainers.sh`, which tops up mAIners with ICP.
- Never send cycles directly to a mAIner, also not with `../scripts/topup.sh` or
  `../scripts/fund_mainers.sh`: the protocol burns most of them as an unofficial top-up.
  The upgrade README describes the official flow.
- Read the state before a call and check it after. Some flags are toggles, some calls return
  `Ok` before the work is done, and a call that timed out may still have run. Stop at the
  first unexpected result.
- The deploy identity is the first line of the git-ignored `.icp-identity` in the root of
  the funnAI main clone that is not blank or a comment. Pass it to every `dfx` command with
  `--identity <name>`. Scripts and `make` targets take no deploy identity and would use the
  active one: put `DFX_IDENTITY=<name>` in front of them. The `--identity` of
  `../scripts/official_topup.sh` is the identity that pays the ICP, not the deploy identity.
  If `.icp-identity` is missing, ask; never guess a name or fall back to the active identity.

## Upgrades

- Deploy only merged code. Take the steps, and the decision whether the protocol must be
  paused, from `../README-prd-upgrade-commands.md`. If a step is missing or wrong, settle it
  with the person and correct the README; do not improvise.
- Each deploy to prd updates `../WASM-HASHES.md` with the new commit and hash.

## Changing code

- Put every `await` and `await*` inside `try`/`catch`. Where a flag or a reservation is set
  before the wait, release it in `finally`.
- An upgrade keeps the state of a running canister. Stable types and the Candid interface
  must stay compatible; ask before you build a change that needs a migration or a reinstall.
- When a Candid interface changes, the website's copy in funnAI's `src/declarations/` must
  be regenerated too.
- Never edit generated files by hand: `declarations/` folders and built `.wasm` and `.did`
  files.
- `llms/llama_cpp_canister` is a copy of a release of
  [onicai/llama_cpp_canister](https://github.com/onicai/llama_cpp_canister). Never edit it:
  a fix goes to that repo, and comes here with its next release. Its `README-instructions.md`
  describes how to take one over.

## Security vulnerabilities

This repo is public. When you find a flaw that an attacker could use, in code that is released or
runs on prd, tell only the person. Do not write it in a commit, branch name, pull request, issue
or CI run, and do not try it on a mainnet network. Follow "Security vulnerabilities" in
`../README-prd-upgrade-commands.md`.

## Tests

- `cicd-ubuntu` runs on every push that touches a Motoko canister or `requirements.txt`. For
  each canister it builds the wasm in Docker and runs the smoke tests in
  `src/<canister>/test` on a local network. Other changes, also in `llms/`, start no run.
- The same smoke tests run with `make smoketest` in the canister's folder. That stops the
  local dfx network and starts it again empty.
- Pushing a `release-N` tag on a commit of `main` starts `cicd-ubuntu` too. When it passes, it
  publishes a GitHub release with the wasm, Candid and stable-types file of each canister and
  their sha256. funnAI has its own releases and numbering.
- `verify-wasm` is started by hand. It rebuilds each canister and compares its hash with the
  deployed one.
