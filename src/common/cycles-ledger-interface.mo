// The part of the cycles ledger GameState uses: https://dashboard.internetcomputer.org/canister/um5iw-rqaaa-aaaaq-qaaba-cai

module CyclesLedger {
  public type Account = { owner : Principal; subaccount : ?Blob };
  public type DepositArgs = { to : Account; memo : ?Blob };
  public type DepositResult = { balance : Nat; block_index : Nat };
  public type CYCLES_LEDGER = actor {
    deposit : shared DepositArgs -> async DepositResult;
  };
};
