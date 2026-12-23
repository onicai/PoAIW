// Stands in for the FUNNAI ledger in test_payouts.py: it passes a mint on to the real ledger, and loses the answer on request
persistent actor {
    type Account = { owner : Principal; subaccount : ?Blob };
    type TransferArg = {
        to : Account;
        fee : ?Nat;
        memo : ?Blob;
        from_subaccount : ?Blob;
        created_at_time : ?Nat64;
        amount : Nat;
    };
    type TransferError = {
        #GenericError : { message : Text; error_code : Nat };
        #TemporarilyUnavailable;
        #BadBurn : { min_burn_amount : Nat };
        #Duplicate : { duplicate_of : Nat };
        #BadFee : { expected_fee : Nat };
        #CreatedInFuture : { ledger_time : Nat64 };
        #TooOld;
        #InsufficientFunds : { balance : Nat };
    };
    type Ledger = actor { icrc1_transfer : TransferArg -> async { #Ok : Nat; #Err : TransferError } };

    var ledger : Text = "aaaaa-aa";
    var losing : Bool = false;
    var answers : [Text] = [];

    public func setLedger(id : Text) : async () { ledger := id };
    public func loseAnswers(on : Bool) : async () { losing := on };
    public query func getLastAnswer() : async Text { answers[0] };

    public func icrc1_transfer(arg : TransferArg) : async { #Ok : Nat; #Err : TransferError } {
        let answer = await (actor (ledger) : Ledger).icrc1_transfer(arg);
        assert not losing;
        answers := [debug_show (answer)];
        answer;
    };
};
