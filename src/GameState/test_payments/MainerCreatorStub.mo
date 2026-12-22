// Stands in for the mAInerCreator in test_payments.py: it holds a purchase, or refuses to revoke a role, on request
persistent actor {
    var holding : Bool = false;
    var waiting : Bool = false;

    public func hold(on : Bool) : async () { holding := on };
    public query func isWaiting() : async Bool { waiting };

    public func assignAdminRoleOnMainerCanister(_ : Any) : async {
        #Ok : { principal : Text; role : { #AdminUpdate; #AdminQuery }; assignedBy : Text; assignedAt : Nat64; note : Text };
    } {
        while (holding) {
            waiting := true;
            await async {};
        };
        waiting := false;
        #Ok({ principal = ""; role = #AdminQuery; assignedBy = ""; assignedAt = 0; note = "" });
    };

    public func revokeAdminRoleOnMainerCanister(_ : Any) : async { #Ok : Text } {
        assert false;
        #Ok("");
    };
};
