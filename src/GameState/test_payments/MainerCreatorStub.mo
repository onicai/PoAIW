// Stands in for the mAInerCreator and the ShareService in test_payments.py: it holds a call, or refuses it, on request
import Prim "mo:⛔";

persistent actor {
    var held : Text = "";
    var waiting : Bool = false;
    var refusing : Bool = false;
    var created : Nat = 0;

    public func hold(method : Text) : async () { held := method };
    public query func isWaiting() : async Bool { waiting };
    public func refuseCreation(on : Bool) : async () { refusing := on };
    public query func getCreated() : async Nat { created };

    private func waitWhileHeld(method : Text) : async* () {
        while (held == method) {
            waiting := true;
            await async {};
        };
        waiting := false;
    };

    public func health() : async { #Ok : { status_code : Nat16 } } {
        await* waitWhileHeld("health");
        #Ok({ status_code = 200 });
    };

    public func createCanister(_ : Any) : async { #Ok : { creationResult : Text; newCanisterId : Text; subnet : Text } } {
        await* waitWhileHeld("createCanister");
        assert not refusing;
        created += 1;
        #Ok({ creationResult = "Success"; newCanisterId = "created-" # debug_show (Prim.time()); subnet = "" });
    };

    public func assignAdminRoleOnMainerCanister(_ : Any) : async {
        #Ok : { principal : Text; role : { #AdminUpdate; #AdminQuery }; assignedBy : Text; assignedAt : Nat64; note : Text };
    } {
        await* waitWhileHeld("assignAdminRoleOnMainerCanister");
        #Ok({ principal = ""; role = #AdminQuery; assignedBy = ""; assignedAt = 0; note = "" });
    };

    public func revokeAdminRoleOnMainerCanister(_ : Any) : async { #Ok : Text } {
        assert false;
        #Ok("");
    };

    // These end with a call to GameState's addMainerAgentCanister, which the test makes itself
    public func setupCanister(_ : Any) : async () {};
    public func upgradeMainerctrl(_ : Any) : async () {};
    public func reinstallMainerctrl(_ : Any) : async () {};
};
