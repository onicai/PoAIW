import D "mo:base/Debug";
import Buffer "mo:base/Buffer";
import Principal "mo:base/Principal";
import Text "mo:base/Text";
import Blob "mo:base/Blob";
import Nat8 "mo:base/Nat8";
import Cycles "mo:base/ExperimentalCycles";
import HashMap "mo:base/HashMap";
import Nat64 "mo:base/Nat64";
import Int "mo:base/Int";
import Time "mo:base/Time";
import Iter "mo:base/Iter";
import List "mo:base/List";
import Option "mo:base/Option";
import Nat "mo:base/Nat";
import Order "mo:base/Order";
import Error "mo:base/Error";
import Hash "mo:base/Hash";
import Array "mo:base/Array";
import Trie "mo:base/Trie";
import { setTimer; recurringTimer } = "mo:base/Timer";
import Timer "mo:base/Timer";

import ICRC7 "mo:icrc7-mo";
import ICRC37 "mo:icrc37-mo";

import Types "../../common/Types";
import ICManagementCanister "../../common/ICManagementCanister";
import TokenLedger "../../common/icp-ledger-interface";
import Constants "../../common/Constants";
import CMC "../../common/cycles-minting-canister-interface";

import Utils "Utils";
import NFT "NFT";

persistent actor class GameStateCanister() = this {

    transient let IC0 : ICManagementCanister.IC_Management = actor ("aaaaa-aa");

    // Function to verify that canister is up & running
    public shared query func health() : async Types.StatusCodeRecordResult {
        return #Ok({ status_code = 200 });
    };

    public shared query func getCanisterPrincipal() : async Text {
        return Principal.toText(Principal.fromActor(this));
    };

    // Flag to pause protocol
    var PAUSE_PROTOCOL : Bool = true;

    public shared (msg) func togglePauseProtocolFlagAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        PAUSE_PROTOCOL := not PAUSE_PROTOCOL;
        let authRecord = { auth = "You set the flag to " # debug_show(PAUSE_PROTOCOL) };
        return #Ok(authRecord);
    };

    public query func getPauseProtocolFlag() : async Types.FlagResult {
        return #Ok({ flag = PAUSE_PROTOCOL });
    };

    // While false, the marketplace takes no new listings, reservations or purchases. Cancelling still works.
    var MARKETPLACE_OPEN : Bool = false;
    transient let MARKETPLACE_CLOSED_MESSAGE : Text = "The marketplace is currently closed";

    public shared (msg) func setMarketplaceOpenAdmin(open : Bool) : async Types.AuthRecordResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        MARKETPLACE_OPEN := open;
        let authRecord = { auth = "You set MARKETPLACE_OPEN to " # debug_show(MARKETPLACE_OPEN) };
        return #Ok(authRecord);
    };

    public query func getMarketplaceOpenFlag() : async Types.FlagResult {
        return #Ok({ flag = MARKETPLACE_OPEN });
    };

    // Receive cycles from other protocol canisters
    var cyclesTransactionsStorage : List.List<Types.CyclesTransaction> = List.nil<Types.CyclesTransaction>();
    
    public query (msg) func getCyclesTransactionsAdmin() : async Types.CyclesTransactionsResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(List.toArray(cyclesTransactionsStorage));
    };
    
    public shared (msg) func addCycles() : async Types.AddCyclesResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let currentCyclesBalance : Nat = Cycles.balance();
        // Accept the cycles the call is charged with
        let cyclesAdded = Cycles.accept<system>(Cycles.available());
        D.print("Game State: addCycles - Accepted " # Nat.toText(cyclesAdded) # " Cycles from caller " # Principal.toText(msg.caller));

        if (cyclesAdded < 100 * Constants.CYCLES_BILLION) {
            D.print("Game State: addCycles - call with few Cycles from caller " # Principal.toText(msg.caller));
            return #Err(#Unauthorized);
        };

        // Store the transaction
        let transactionEntry : Types.CyclesTransaction = {
            amountAdded : Nat = cyclesAdded;
            newOfficialCycleBalance : Nat = Cycles.balance();
            creationTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
            sentBy : Principal = msg.caller;
            succeeded : Bool = true;
            previousCyclesBalance : Nat = currentCyclesBalance;
        };
        cyclesTransactionsStorage := List.push<Types.CyclesTransaction>(transactionEntry, cyclesTransactionsStorage);
        
        return #Ok({
            added : Bool = true;
            amount : Nat = cyclesAdded;
        });
    };

    // Flag to indicate if whitelist phase is going on
    var WHITELIST_PHASE_ACTIVE : Bool = false;

    public shared (msg) func toggleWhitelistPhaseActiveFlagAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        WHITELIST_PHASE_ACTIVE := not WHITELIST_PHASE_ACTIVE;
        let authRecord = { auth = "You set the flag to " # debug_show(WHITELIST_PHASE_ACTIVE) };
        return #Ok(authRecord);
    };

    public query func getIsWhitelistPhaseActive() : async Types.FlagResult {
        return #Ok({ flag = WHITELIST_PHASE_ACTIVE });
    };

    // Flag to disable whitelist mAIner creation flow
    var PAUSE_WHITELIST_MAINER_CREATION : Bool = true;

    public shared (msg) func togglePauseWhitelistMainerCreationFlagAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        PAUSE_WHITELIST_MAINER_CREATION := not PAUSE_WHITELIST_MAINER_CREATION;
        let authRecord = { auth = "You set the flag to " # debug_show(PAUSE_WHITELIST_MAINER_CREATION) };
        return #Ok(authRecord);
    };

    public query func getPauseWhitelistMainerCreationFlag() : async Types.FlagResult {
        return #Ok({ flag = PAUSE_WHITELIST_MAINER_CREATION });
    };

    // Limit on how many mAIners may be created
    var LIMIT_SHARED_MAINERS : Nat = 0;
    var LIMIT_OWN_MAINERS : Nat = 0;

    // Counter for generating sequential challenge IDs
    var challengeIdCounter : Nat = 0;

    // Counter for generating sequential mainer prompt IDs
    var mainerPromptIdCounter : Nat = 0;

    // Counter for generating sequential judge prompt IDs
    var judgePromptIdCounter : Nat = 0;

    // Counter for generating sequential submission IDs
    var submissionIdCounter : Nat = 0;

    public shared (msg) func setLimitForCreatingMainerAdmin(newLimitInput : Types.MainerLimitInput) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        switch (newLimitInput.mainerType) {
            case (#Own) {
                LIMIT_OWN_MAINERS := newLimitInput.newLimit;
                let authRecord = { auth = "You set LIMIT_OWN_MAINERS to " # debug_show(LIMIT_OWN_MAINERS) };
                return #Ok(authRecord);
            };
            case (#ShareAgent) {
                LIMIT_SHARED_MAINERS := newLimitInput.newLimit;
                let authRecord = { auth = "You set LIMIT_SHARED_MAINERS to " # debug_show(LIMIT_SHARED_MAINERS) };
                return #Ok(authRecord);
            };
            case (_) { return #Err(#Unauthorized); }
        };
    };

    public shared query (msg) func getLimitForCreatingMainerAdmin(checkInput : Types.CheckMainerLimit) : async Types.NatResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        switch (checkInput.mainerType) {
            case (#Own) {
                return #Ok(LIMIT_OWN_MAINERS);
            };
            case (#ShareAgent) {
                return #Ok(LIMIT_SHARED_MAINERS);
            };
            case (_) { return #Err(#Unauthorized); }
        };
    };

    var BUFFER_MAINER_CREATION : Nat = 7;

    public shared (msg) func setBufferMainerCreation(newBuffer : Nat) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        BUFFER_MAINER_CREATION := newBuffer;
        let authRecord = { auth = "You set the buffer." };
        return #Ok(authRecord);
    };

    public query (msg) func getBufferMainerCreation() : async Types.NatResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(BUFFER_MAINER_CREATION);
    };

    // Function for the frontend to poll
    public query func shouldCreatingMainersBeStopped(checkInput : Types.CheckMainerLimit) : async Types.FlagResult {
        let buffer = BUFFER_MAINER_CREATION; // to guard against concurrent creations that would leave the user in a state where they paid for the mAIner creation but the protocol blocks it due to the limit
        switch (checkInput.mainerType) {
            case (#Own) {
                if (getNumberMainerAgents(checkInput.mainerType) + buffer >= LIMIT_OWN_MAINERS) {
                    return #Ok({ flag = true });
                };
            };
            case (#ShareAgent) {
                if (getNumberMainerAgents(checkInput.mainerType) + buffer >= LIMIT_SHARED_MAINERS) {
                    return #Ok({ flag = true });
                };
            };
            case (_) { return #Ok({ flag = false }); }
        };
        return #Ok({ flag = false });
    };

    private func isLimitForCreatingMainerReached(mainerType : Types.MainerAgentCanisterType) : Bool {
        switch (mainerType) {
            case (#Own) {
                if (getNumberMainerAgents(mainerType) >= LIMIT_OWN_MAINERS) {
                    return true;
                };
            };
            case (#ShareAgent) {
                if (getNumberMainerAgents(mainerType) >= LIMIT_SHARED_MAINERS) {
                    return true;
                };
            };
            case (_) { return true; }
        };
        return false;
    };

    // Token Ledger
    var TOKEN_LEDGER_CANISTER_ID : Text = "vpyot-zqaaa-aaaaa-qavaq-cai";

    transient let ICP_LEDGER_ACTOR : TokenLedger.TOKEN_LEDGER = Types.IcpLedger_Actor;

    transient let CMC_ACTOR : CMC.CYCLES_MINTING_CANISTER = Types.CyclesMintingCanister_Actor;

    public shared (msg) func setTokenLedgerCanisterId(_token_ledger_canister_id : Text) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        TOKEN_LEDGER_CANISTER_ID := _token_ledger_canister_id;
        let authRecord = { auth = "You set the token ledger canister id for this canister." };
        return #Ok(authRecord);
    };

    // Treasury Canister
    var TREASURY_CANISTER_ID : Text = "qbhxa-ziaaa-aaaaa-qbqza-cai";

    public shared (msg) func setTreasuryCanisterId(_treasury_canister_id : Text) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        TREASURY_CANISTER_ID := _treasury_canister_id;
        let authRecord = { auth = "You set the treasury canister id." };
        return #Ok(authRecord);
    };

    public query (msg) func getTreasuryCanisterId() : async Text {
        if (Principal.isAnonymous(msg.caller)) {
            return "#Err(#Unauthorized)";
        };
        if (not Principal.isController(msg.caller)) {
            return "#Err(#Unauthorized)";
        };
        return TREASURY_CANISTER_ID;
    };

    // Flag to disable disbursements to treasury
    var DISBURSE_FUNDS_TO_TREASURY : Bool = false;

    public shared (msg) func toggleDisburseFundsToTreasuryFlagAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        DISBURSE_FUNDS_TO_TREASURY := not DISBURSE_FUNDS_TO_TREASURY;
        let authRecord = { auth = "You set the flag to " # debug_show(DISBURSE_FUNDS_TO_TREASURY) };
        return #Ok(authRecord);
    };

    public query (msg) func getDisburseFundsToTreasuryFlag() : async Types.FlagResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok({ flag = DISBURSE_FUNDS_TO_TREASURY });
    };

    // Flag to disable disbursements to team
    var DISBURSE_FUNDS_TO_TEAM : Bool = false;

    public shared (msg) func toggleDisburseFundsToTeamFlagAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        DISBURSE_FUNDS_TO_TEAM := not DISBURSE_FUNDS_TO_TEAM;
        let authRecord = { auth = "You set the flag to " # debug_show(DISBURSE_FUNDS_TO_TEAM) };
        return #Ok(authRecord);
    };

    public query (msg) func getDisburseFundsToTeamFlag() : async Types.FlagResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok({ flag = DISBURSE_FUNDS_TO_TEAM });
    };

    // Threshold of minimum ICP balance Game State should keep
    var MINIMUM_ICP_BALANCE : Nat = 30; // in full ICP

    public shared (msg) func setMinimumIcpBalance(newBalance : Nat) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        MINIMUM_ICP_BALANCE := newBalance;
        let authRecord = { auth = "You set the balance." };
        return #Ok(authRecord);
    };

    public query (msg) func getMinimumIcpBalance() : async Types.NatResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(MINIMUM_ICP_BALANCE);
    };

    // Function for admin to disburse 10 ICP to treasury
    public shared (msg) func disburseIcpToTreasuryAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not DISBURSE_FUNDS_TO_TREASURY) {
            return #Err(#Unauthorized);
        };
        let icpToDisburse : Nat = 10; // full ICP
        let E8S_PER_ICP : Nat = 100_000_000; // 10^8 e8s per ICP
        let amountForTransfer : TokenLedger.Tokens = { e8s : Nat64 = Nat64.fromNat(icpToDisburse * E8S_PER_ICP); };
        let transferArgs : Types.IcpTransferArgs = {
            amount : TokenLedger.Tokens = amountForTransfer;
            toPrincipal : Principal = Principal.fromText(TREASURY_CANISTER_ID);
            toSubaccount : ?Blob = null;            
        };

        let transferResult : Types.IcpTransferResult = await transfer(transferArgs);

        // check if the transfer was successfull
        switch (transferResult) {
            case (#Err(transferError)) {
                return #Err(#Other("Couldn't transfer funds:\n" # debug_show (transferError)));
            };
            case (#Ok(blockIndex)) {
                let authRecord = { auth = "You disbursed ICP with this block index: " # debug_show (blockIndex) };
                return #Ok(authRecord);
            };
        };
    };

    // Function for admin to test disbursement of incoming ICP to treasury (with small amount)
    public shared (msg) func testDisbursementToTreasuryAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not DISBURSE_FUNDS_TO_TREASURY) {
            return #Err(#Unauthorized);
        };
        let icpToDisburse : Nat = 10_000_000; // 10^8 e8s per ICP, so 0.1 ICP
        D.print("GameState: testDisbursementToTreasuryAdmin - icpToDisburse: " # debug_show(icpToDisburse)); 

        let transferResult : Types.AuthRecordResult = await disburseIncomingFundsToTreasury(icpToDisburse);
        D.print("GameState: testDisbursementToTreasuryAdmin - transferResult: " # debug_show(transferResult)); 
        // check if the transfer was successfull
        switch (transferResult) {
            case (#Err(transferError)) {
                return #Err(#Other("Couldn't transfer funds:\n" # debug_show (transferError)));
            };
            case (#Ok(authRecord)) {
                return #Ok(authRecord);
            };
        };
    };

    private func disburseIncomingFundsToTreasury(amountToDisburse : Nat) : async Types.AuthRecordResult {
        D.print("GameState: disburseIncomingFundsToTreasury - DISBURSE_FUNDS_TO_TREASURY: " # debug_show(DISBURSE_FUNDS_TO_TREASURY)); 
        if (not DISBURSE_FUNDS_TO_TREASURY) {
            return #Err(#Unauthorized);
        };
        D.print("GameState: disburseIncomingFundsToTreasury - amountToDisburse: " # debug_show(amountToDisburse)); 
        // amountToDisburse is in e8s
        let E8S_PER_ICP : Nat = 100_000_000; // 10^8 e8s per ICP
        if (amountToDisburse > 10 * E8S_PER_ICP) {
            // Block big disbursements as a security measurement
            return #Err(#Unauthorized);
        };
        
        let amountForTransfer : TokenLedger.Tokens = { e8s : Nat64 = Nat64.fromNat(amountToDisburse); };
        D.print("GameState: disburseIncomingFundsToTreasury - amountForTransfer: " # debug_show(amountForTransfer)); 
        let transferArgs : Types.IcpTransferArgs = {
            amount : TokenLedger.Tokens = amountForTransfer;
            toPrincipal : Principal = Principal.fromText(TREASURY_CANISTER_ID);
            toSubaccount : ?Blob = null;            
        };
        D.print("GameState: disburseIncomingFundsToTreasury - transferArgs: " # debug_show(transferArgs)); 

        let transferResult : Types.IcpTransferResult = await transfer(transferArgs);
        D.print("GameState: disburseIncomingFundsToTreasury - transferResult: " # debug_show(transferResult)); 

        // Check if the transfer was successful
        switch (transferResult) {
            case (#Err(transferError)) {
                D.print("GameState: disburseIncomingFundsToTreasury - transferError: " # debug_show(transferError)); 
                return #Err(#Other("Couldn't transfer funds:\n" # debug_show (transferError)));
            };
            case (#Ok(blockIndex)) {
                D.print("GameState: disburseIncomingFundsToTreasury - blockIndex: " # debug_show(blockIndex)); 
                // Notify treasury canister so it can handle the disbursement
                let Treasury_Actor : Types.TreasuryCanister_Actor = actor (TREASURY_CANISTER_ID);
                try {
                    let notifyResult = await Treasury_Actor.notifyDisbursement({
                        transactionId : Nat64 = blockIndex;
                        disbursementAmount : Nat = amountToDisburse;
                    });
                    D.print("GameState: disburseIncomingFundsToTreasury - notifyResult: " # debug_show(notifyResult)); 
                } catch (e) {
                    D.print("GameState: disburseIncomingFundsToTreasury - Failed to notify treasury canister: " # Error.message(e));      
                    return #Err(#Other("GameState: disburseIncomingFundsToTreasury - Failed to notify treasury canister: " # Error.message(e)));
                };

                let authRecord = { auth = "You disbursed ICP with this block index: " # debug_show (blockIndex) };
                return #Ok(authRecord);
            };
        };
    };

    // Recorded before each payout and removed once it is paid. A stopping canister refuses its own calls,
    // so nothing else would show a payout that was about to start when an upgrade begins.
    var failedTeamPayouts : [Types.FailedTeamPayout] = [];
    transient let teamPayoutsInFlight : HashMap.HashMap<Nat64, ()> = HashMap.HashMap(0, Nat64.equal, func(block : Nat64) : Hash.Hash { Text.hash(Nat64.toText(block)) });
    var closedPayouts : List.List<Types.ClosedPayout> = List.nil<Types.ClosedPayout>();

    private func removeFailedTeamPayout(paymentTransactionBlockId : Nat64) {
        failedTeamPayouts := Array.filter<Types.FailedTeamPayout>(failedTeamPayouts, func(p) { p.paymentTransactionBlockId != paymentTransactionBlockId });
    };

    private func putFailedTeamPayout(paymentTransactionBlockId : Nat64, amountE8s : Nat, reason : Text) {
        D.print("GameState: putFailedTeamPayout - " # debug_show(paymentTransactionBlockId, amountE8s, reason));
        removeFailedTeamPayout(paymentTransactionBlockId);
        failedTeamPayouts := Array.append<Types.FailedTeamPayout>(failedTeamPayouts, [{ paymentTransactionBlockId; amountE8s; recordedAt = Nat64.fromNat(Int.abs(Time.now())); reason }]);
    };

    private func putClosedPayout(payout : { #Reward : Types.UnpaidReward; #TeamPayout : Types.FailedTeamPayout }, closedBy : Principal, note : Text) {
        closedPayouts := List.push<Types.ClosedPayout>({ payout; closedAt = Nat64.fromNat(Int.abs(Time.now())); closedBy; note }, closedPayouts);
    };

    public query (msg) func getFailedTeamPayoutsAdmin() : async Types.FailedTeamPayoutsResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(failedTeamPayouts);
    };

    // Closing sends nothing
    public shared (msg) func closeFailedTeamPayoutAdmin(input : Types.CloseFailedTeamPayoutInput) : async Types.AuthRecordResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        switch (Array.find<Types.FailedTeamPayout>(failedTeamPayouts, func(p) { p.paymentTransactionBlockId == input.paymentTransactionBlockId })) {
            case (null) { return #Err(#InvalidId); };
            case (?payout) {
                if (teamPayoutsInFlight.get(input.paymentTransactionBlockId) != null) {
                    return #Err(#Other("This payout is being sent right now"));
                };
                putClosedPayout(#TeamPayout(payout), msg.caller, input.note);
                removeFailedTeamPayout(input.paymentTransactionBlockId);
                return #Ok({ auth = "You closed the team payout of payment block " # Nat64.toText(input.paymentTransactionBlockId) });
            };
        };
    };

    // The rewards and team payouts that an admin closed
    public query (msg) func getClosedPayoutsAdmin() : async Types.ClosedPayoutsResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(List.toArray(closedPayouts));
    };

    // The caller has recorded the payout with putFailedTeamPayout
    private func disburseIncomingFundsToTeam(amountToDisburse : Nat, paymentTransactionBlockId : Nat64) : async () {
        // amountToDisburse is in e8s
        let E8S_PER_ICP : Nat = 100_000_000; // 10^8 e8s per ICP
        if (amountToDisburse > 100 * E8S_PER_ICP) {
            // Block big disbursements as a security measurement
            putFailedTeamPayout(paymentTransactionBlockId, amountToDisburse, "Not sent: above the cap of 100 ICP");
            return;
        };

        let transferArgs : Types.IcpTransferArgsAccount = {
            amount : TokenLedger.Tokens = { e8s : Nat64 = Nat64.fromNat(amountToDisburse); };
            to = TEAM_WALLET_ADDRESS;
        };
        putFailedTeamPayout(paymentTransactionBlockId, amountToDisburse, "Being sent right now. Don't pay it by hand");
        teamPayoutsInFlight.put(paymentTransactionBlockId, ());
        let transferResult : Types.IcpTransferResult = try {
            await transferToTeam(transferArgs, paymentTransactionBlockId);
        } catch (e) {
            #Err(#Other(UNKNOWN_IF_SENT # Error.message(e)));
        } finally {
            teamPayoutsInFlight.delete(paymentTransactionBlockId);
        };
        D.print("GameState: disburseIncomingFundsToTeam - transferResult: " # debug_show(transferResult));

        switch (transferResult) {
            case (#Err(#Other(reason))) { putFailedTeamPayout(paymentTransactionBlockId, amountToDisburse, reason); };
            case (#Err(error)) { putFailedTeamPayout(paymentTransactionBlockId, amountToDisburse, debug_show(error)); };
            case (#Ok(_)) { removeFailedTeamPayout(paymentTransactionBlockId); };
        };
    };

    transient let UNKNOWN_IF_SENT : Text = "Unknown if sent, check the ledger: ";

    // ICP Ledger
    private func transfer(args : Types.IcpTransferArgs) : async Types.IcpTransferResult {
        D.print(
            "Transferring "
            # debug_show (args.amount)
            # " tokens to TREASURY_CANISTER_ID "
            # debug_show (TREASURY_CANISTER_ID)
        );

        let treasuryAccount : TokenLedger.Account = {
            owner : Principal = Principal.fromText(TREASURY_CANISTER_ID);
            subaccount : ?Blob = null;
        };

        let transferArg : TokenLedger.TransferArg = {
            memo : ?Blob = null;
            amount : Nat = Nat64.toNat(args.amount.e8s);
            // the ICP ledger charges 10_000 e8s for a transfer
            fee : ?Nat = null;
            // we are transferring from the canisters default subaccount, therefore we don't need to specify it
            from_subaccount : ?Blob = null;
            // we hardcode the treasury info as an account identifier
            to : TokenLedger.Account = treasuryAccount;
            // a timestamp indicating when the transaction was created by the caller; if it is not specified by the caller then this is set to the current ICP time
            created_at_time : ?Nat64 = null;
        };

        try {           
            let transferResult : TokenLedger.Result = await ICP_LEDGER_ACTOR.icrc1_transfer(transferArg);

            // Check if the transfer was successful
            switch (transferResult) {
                case (#Err(transferError)) {
                    return #Err(#Other("Couldn't transfer funds:\n" # debug_show (transferError)));
                };
                case (#Ok(blockIndex)) { return #Ok(Nat64.fromNat(blockIndex)) };
            };
        } catch (error : Error) {
            // catch any errors that might occur during the transfer
            return #Err(#Other("Reject message: " # Error.message(error)));
        };
    };

    // The ledger refuses equal transfers at the same ledger time as duplicates, so each payout needs its own memo
    private func transferToTeam(args : Types.IcpTransferArgsAccount, memo : Nat64) : async Types.IcpTransferResult {
        let derivedTeamWalletAccount : Text = Utils.bytesToText(Blob.toArray(TEAM_WALLET_ADDRESS));
        if (derivedTeamWalletAccount != TEAM_WALLET_ICP_NATIVE_ACCOUNT_IDENTIFIER) {
            return #Err(#Other("Team wallet account derivation mismatch"));
        };

        D.print(
            "Transferring "
            # debug_show (args.amount)
            # " tokens to TEAM_WALLET_ADDRESS "
            # debug_show (TEAM_WALLET_ADDRESS)
        );

        if (args.to != TEAM_WALLET_ADDRESS) {
            return #Err(#Other("Invalid transfer destination for transferToTeam. Expected ICP native account id: " # TEAM_WALLET_ICP_NATIVE_ACCOUNT_IDENTIFIER));
        };

        let transferArgs : TokenLedger.TransferArgs = {
            to : Blob = args.to;
            fee : TokenLedger.Tokens = { e8s : Nat64 = 10_000; };
            memo : Nat64 = memo;
            from_subaccount : ?Blob = null;
            created_at_time = null;
            amount : TokenLedger.Tokens = args.amount;
        };

        try {           
            let transferResult : TokenLedger.Result_6 = await ICP_LEDGER_ACTOR.transfer(transferArgs);

            // Check if the transfer was successful
            switch (transferResult) {
                case (#Err(transferError)) {
                    return #Err(#Other("Not sent: " # debug_show (transferError)));
                };
                case (#Ok(blockIndex)) { return #Ok(blockIndex) };
            };
        } catch (error : Error) {
            // catch any errors that might occur during the transfer
            return #Err(#Other(UNKNOWN_IF_SENT # Error.message(error)));
        };
    };

    // Code Verification for all mAIner agents
        // Users should not be able to tamper with the mAIner code

    // mAIner agent wasm module hash that must match
        // -> For now, do not make it stable, so it can be updated via a canister upgrade
    transient var officialMainerAgentCanisterWasmHash : Blob = "\f5\d5\ab\57\f4\be\2d\c1\b2\1e\eb\51\02\1f\95\74\1f\3f\72\39\c5\c9\31\b1\e9\15\7d\73\4c\fc\8e\d8";
    var officialMainerAgentCanisterWasmHashVersion : Nat = 0;
    var officialMainerAgentCanisterWasmHashRecord : Types.CanisterWasmHashRecord = {
        wasmHash : Blob = officialMainerAgentCanisterWasmHash;
        creationTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
        createdBy : Principal = Principal.fromActor(this);
        version : Nat = officialMainerAgentCanisterWasmHashVersion;
        textNote : Text = "initial record";
    };

    var previousMainerAgentCanisterWasmHashRecords : List.List<Types.CanisterWasmHashRecord> = List.nil<Types.CanisterWasmHashRecord>();

    // Update the wasm hash record for the mAIner with the new wasm hash as input
    public shared (msg) func setOfficialMainerAgentCanisterWasmHashAdmin(updateWasmHashInput : Types.UpdateWasmHashInput) : async Types.CanisterWasmHashRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        // Increment version
        officialMainerAgentCanisterWasmHashVersion := officialMainerAgentCanisterWasmHashVersion + 1;
        // Archive current record
        previousMainerAgentCanisterWasmHashRecords := List.push<Types.CanisterWasmHashRecord>(officialMainerAgentCanisterWasmHashRecord, previousMainerAgentCanisterWasmHashRecords);
        // Update to new record
        let newMainerAgentCanisterWasmHashRecord : Types.CanisterWasmHashRecord = {
            wasmHash : Blob = updateWasmHashInput.wasmHash;
            creationTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
            createdBy : Principal = msg.caller;
            version : Nat = officialMainerAgentCanisterWasmHashVersion;
            textNote : Text = updateWasmHashInput.textNote;
        };
        officialMainerAgentCanisterWasmHashRecord := newMainerAgentCanisterWasmHashRecord;
        officialMainerAgentCanisterWasmHash := updateWasmHashInput.wasmHash;

        return #Ok(newMainerAgentCanisterWasmHashRecord);
    };

    // Update the wasm hash record for the mAIner by getting the new wasm hash from a running mAIner
    public shared (msg) func deriveNewMainerAgentCanisterWasmHashAdmin(deriveWasmHashInput : Types.DeriveWasmHashInput) : async Types.CanisterWasmHashRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        // Get the mAIner canister's wasm module hash
        let IC_Management_Actor : ICManagementCanister.IC_Management = actor ("aaaaa-aa");
        try {
            let agentCanisterInfo = await IC_Management_Actor.canister_info({
                canister_id = Principal.fromText(deriveWasmHashInput.address);
                num_requested_changes = ?0;
            });  
            // Verify agent canister's wasm module hash
            switch (agentCanisterInfo.module_hash) {
                case (null) {
                    D.print("GameState: deriveOfficialMainerAgentCanisterWasmHashAdmin - canister has null as module hash: " # debug_show(deriveWasmHashInput));  
                    D.print("GameState: deriveOfficialMainerAgentCanisterWasmHashAdmin - agentCanisterInfo with null as module hash: " # debug_show(agentCanisterInfo));
                    return #Err(#Other("GameState: deriveOfficialMainerAgentCanisterWasmHashAdmin - canister has null as module hash: " # debug_show(deriveWasmHashInput)));
                };
                case (?agentModuleHash) {
                    D.print("GameState: deriveOfficialMainerAgentCanisterWasmHashAdmin - canister has module hash: " # debug_show(deriveWasmHashInput));  
                    D.print("GameState: deriveOfficialMainerAgentCanisterWasmHashAdmin - agentCanisterInfo with module hash: " # debug_show(agentCanisterInfo));
                    // Increment version
                    officialMainerAgentCanisterWasmHashVersion := officialMainerAgentCanisterWasmHashVersion + 1;
                    // Archive current record
                    previousMainerAgentCanisterWasmHashRecords := List.push<Types.CanisterWasmHashRecord>(officialMainerAgentCanisterWasmHashRecord, previousMainerAgentCanisterWasmHashRecords);
                    // Update to new record
                    let newMainerAgentCanisterWasmHashRecord : Types.CanisterWasmHashRecord = {
                        wasmHash : Blob = agentModuleHash;
                        creationTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
                        createdBy : Principal = msg.caller;
                        version : Nat = officialMainerAgentCanisterWasmHashVersion;
                        textNote : Text = deriveWasmHashInput.textNote;
                    };
                    officialMainerAgentCanisterWasmHashRecord := newMainerAgentCanisterWasmHashRecord;
                    officialMainerAgentCanisterWasmHash := agentModuleHash;

                    return #Ok(newMainerAgentCanisterWasmHashRecord);
                };
            };
        } catch (e) {
            D.print("GameState: deriveOfficialMainerAgentCanisterWasmHashAdmin - Failed to retrieve info for mAIner: " # debug_show(deriveWasmHashInput) # Error.message(e));      
            return #Err(#Other("GameState: deriveOfficialMainerAgentCanisterWasmHashAdmin - Failed to retrieve info for mAIner: " # debug_show(deriveWasmHashInput) # Error.message(e)));
        };
    };
    
    public shared (msg) func testMainerCodeIntegrityAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        let allMainerAgents : [Types.OfficialMainerAgentCanister] = getMainerAgents();
        let mainerAgentsIter : Iter.Iter<Types.OfficialMainerAgentCanister> = Iter.fromArray(allMainerAgents);
        
        try {
            // Retrieve each mAIner agent canister's info
            for (agentEntry in mainerAgentsIter) {
                try {
                    let agentCanisterInfo = await IC0.canister_info({
                        canister_id = Principal.fromText(agentEntry.address);
                        num_requested_changes = ?0;
                    });  
                    // Verify agent canister's wasm module hash
                    switch (agentCanisterInfo.module_hash) {
                        case (null) {
                            D.print("GameState: testMainerCodeIntegrityAdmin - agentEntry has null as module hash: " # debug_show(agentEntry));  
                            D.print("GameState: testMainerCodeIntegrityAdmin - agentCanisterInfo with null as module hash: " # debug_show(agentCanisterInfo)); 
                        };
                        case (?agentModuleHash) {
                            if (Blob.equal(agentModuleHash, officialMainerAgentCanisterWasmHashRecord.wasmHash)) {
                                D.print("GameState: testMainerCodeIntegrityAdmin - agentEntry has official module hash: " # debug_show(agentEntry));  
                                D.print("GameState: testMainerCodeIntegrityAdmin - agentCanisterInfo with official module hash: " # debug_show(agentCanisterInfo));
                            } else {
                                D.print("GameState: testMainerCodeIntegrityAdmin - agentEntry didn't pass verification: " # debug_show(agentEntry));  
                                D.print("GameState: testMainerCodeIntegrityAdmin - agentCanisterInfo didn't pass verification: " # debug_show(agentCanisterInfo));
                            };
                        };
                    };
                } catch (e) {
                    D.print("GameState: testMainerCodeIntegrityAdmin - Failed to retrieve info for mAIner: " # debug_show(agentEntry) # Error.message(e));      
                    return #Err(#Other("GameState: testMainerCodeIntegrityAdmin - Failed to retrieve info for mAIner: " # debug_show(agentEntry) # Error.message(e)));
                };
            };
            let authRecord = { auth = "Your test was successful."};
            return #Ok(authRecord);
        } catch (e) {
            D.print("GameState: testMainerCodeIntegrityAdmin - Failed to loop over mAIners: " # Error.message(e));      
            return #Err(#Other("GameState: testMainerCodeIntegrityAdmin - Failed to loop over mAIners: " # Error.message(e)));
        };
    };

    // Game Settings
    var THRESHOLD_ARCHIVE_CLOSED_CHALLENGES : Nat = 150;
    var THRESHOLD_MAX_OPEN_CHALLENGES : Nat = 4; // When above, Challengers will not be given a topic able to generate new challenges
    var THRESHOLD_MAX_OPEN_SUBMISSIONS : Nat = 140; // When above, mAIner agents will not be given a challenge to generate new responses
    var THRESHOLD_SCORED_RESPONSES_PER_CHALLENGE : Nat = 27; // When reached, ranking and winner declaration; challenge is closed
    
    public shared (msg) func setGameStateThresholdsAdmin(thresholds : Types.GameStateTresholds) : async Types.StatusCodeRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        THRESHOLD_ARCHIVE_CLOSED_CHALLENGES := thresholds.thresholdArchiveClosedChallenges;
        THRESHOLD_MAX_OPEN_CHALLENGES := thresholds.thresholdMaxOpenChallenges;
        THRESHOLD_MAX_OPEN_SUBMISSIONS := thresholds.thresholdMaxOpenSubmissions;
        THRESHOLD_SCORED_RESPONSES_PER_CHALLENGE := thresholds.thresholdScoredResponsesPerChallenge;
        return #Ok({ status_code = 200 });
    };

    public shared query (msg) func getGameStateThresholdsAdmin() : async Types.GameStateTresholdsResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let thresholds : Types.GameStateTresholds = {
            thresholdArchiveClosedChallenges = THRESHOLD_ARCHIVE_CLOSED_CHALLENGES;
            thresholdMaxOpenChallenges = THRESHOLD_MAX_OPEN_CHALLENGES;
            thresholdMaxOpenSubmissions = THRESHOLD_MAX_OPEN_SUBMISSIONS;
            thresholdScoredResponsesPerChallenge = THRESHOLD_SCORED_RESPONSES_PER_CHALLENGE;
        };
        return #Ok(thresholds);
    };

    // mAIner Burn Rates
    var cyclesBurnRateDefaultLow : Types.CyclesBurnRate = {
        cycles : Nat = 1 * Constants.CYCLES_TRILLION;
        timeInterval : Types.TimeInterval = #Daily;
    };
    var cyclesBurnRateDefaultMid : Types.CyclesBurnRate = {
        cycles : Nat = 2 * Constants.CYCLES_TRILLION;
        timeInterval : Types.TimeInterval = #Daily;
    };
    var cyclesBurnRateDefaultHigh : Types.CyclesBurnRate = {
        cycles : Nat = 4 * Constants.CYCLES_TRILLION;
        timeInterval : Types.TimeInterval = #Daily;
    };
    var cyclesBurnRateDefaultVeryHigh : Types.CyclesBurnRate = {
        cycles : Nat = 6 * Constants.CYCLES_TRILLION;
        timeInterval : Types.TimeInterval = #Daily;
    };

    public shared (msg) func setCyclesBurnRateAdmin(cyclesBurnRateInput : Types.SetCyclesBurnRateInput) : async Types.StatusCodeRecordResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let cyclesBurnRateDefault = cyclesBurnRateInput.cyclesBurnRateDefault;
        let cyclesBurnRate = cyclesBurnRateInput.cyclesBurnRate;

        switch (cyclesBurnRateDefault) {
            case (#Low) {
                cyclesBurnRateDefaultLow := cyclesBurnRate;
            };
            case (#Mid) {
                cyclesBurnRateDefaultMid := cyclesBurnRate;
            };
            case (#High) {
                cyclesBurnRateDefaultHigh := cyclesBurnRate;
            };
            case (#VeryHigh) {
                cyclesBurnRateDefaultVeryHigh := cyclesBurnRate;
            };
            case (_) {
                return #Err(#Other("Unsupported cyclesBurnRateDefault"));
            };
        };
        return #Ok({ status_code = 200 });
    };

    public shared query (msg) func getCyclesBurnRate(cyclesBurnRateDefault : Types.CyclesBurnRateDefault) : async Types.CyclesBurnRateResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };

        // Only an admin & official mAIner agent canisters may call this
        if (Principal.isController(msg.caller)) {
            // continue
        } else {
            switch (getMainerAgentCanister(Principal.toText(msg.caller))) {
                case (null) { return #Err(#Unauthorized); };
                case (?_) {
                    // continue
                };
            };
        };

        switch (cyclesBurnRateDefault) {
            case (#Low) {
                return #Ok(cyclesBurnRateDefaultLow);
            };
            case (#Mid) {
                return #Ok(cyclesBurnRateDefaultMid);
            };
            case (#High) {
                return #Ok(cyclesBurnRateDefaultHigh);
            };
            case (#VeryHigh) {
                return #Ok(cyclesBurnRateDefaultVeryHigh);
            };
            case (#Custom(customCyclesBurnRate)) {
                return #Ok(customCyclesBurnRate);
            };
            case (_) {
                return #Ok(cyclesBurnRateDefaultLow);
            };
        };
    };

    // Admin is responsible for setting the subnet IDs via the setSubnetsAdmin function
    var SUBNET_SHARE_AGENT_CTRL   : Text = "qdvhd-os4o2-zzrdw-xrcv4-gljou-eztdp-bj326-e6jgr-tkhuc-ql6v2-yqe";
    var SUBNET_SHARE_SERVICE_CTRL : Text = "qdvhd-os4o2-zzrdw-xrcv4-gljou-eztdp-bj326-e6jgr-tkhuc-ql6v2-yqe";
    var SUBNET_SHARE_SERVICE_LLM  : Text = "qdvhd-os4o2-zzrdw-xrcv4-gljou-eztdp-bj326-e6jgr-tkhuc-ql6v2-yqe";

    public shared (msg) func setSubnetsAdmin(subnets : Types.SubnetIds) : async Types.StatusCodeRecordResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        try {
            let _ = Principal.fromText(subnets.subnetShareAgentCtrl);
            SUBNET_SHARE_AGENT_CTRL := subnets.subnetShareAgentCtrl;
        } catch (e) {
            // Ok, just continue, no need to set the subnet ID
        };
        try {
            let _ = Principal.fromText(subnets.subnetShareServiceCtrl);
            SUBNET_SHARE_SERVICE_CTRL := subnets.subnetShareServiceCtrl;
        } catch (e) {
            // Ok, just continue, no need to set the subnet ID
        };
        try {
            let _ = Principal.fromText(subnets.subnetShareServiceLlm);
            SUBNET_SHARE_SERVICE_LLM := subnets.subnetShareServiceLlm;
        } catch (e) {
            // Ok, just continue, no need to set the subnet ID
        };
        return #Ok({ status_code = 200 });
    };

    public shared query (msg) func getSubnetsAdmin() : async Types.SubnetIdsResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let subnets : Types.SubnetIds = {
            subnetShareAgentCtrl = SUBNET_SHARE_AGENT_CTRL;
            subnetShareServiceCtrl = SUBNET_SHARE_SERVICE_CTRL;
            subnetShareServiceLlm = SUBNET_SHARE_SERVICE_LLM;
        };
        return #Ok(subnets);
    };


    // Helper function
    private func getMainerSubnets(mainerAgentCanisterType : Types.MainerAgentCanisterType) : {subnetCtrl : Text; subnetLlm : Text} {       
        switch (mainerAgentCanisterType) {
            case (#Own) {
                return {
                    subnetCtrl = ""; // TODO
                    subnetLlm = "";  // TODO
                };
            };
            case (#ShareAgent) {
                return {
                    subnetCtrl = SUBNET_SHARE_AGENT_CTRL;
                    subnetLlm = "";  // No LLM for ShareAgent
                };
            };
            case (#ShareService) {
                // ShareService mAIners should be on high-performance subnets
                return {
                    subnetCtrl = SUBNET_SHARE_SERVICE_CTRL;
                    subnetLlm = SUBNET_SHARE_SERVICE_LLM;
                };
            };
            case (#NA) {
                return {
                    subnetCtrl = "";
                    subnetLlm = "";
                };
            };
        };
    };

    // Statistics 
    var TOTAL_PROTOCOL_CYCLES_BURNT : Nat = 0;

    transient let CYCLES_BURNT_CHALLENGE_CREATION : Nat = 110 * Constants.CYCLES_BILLION;
    transient let CYCLES_BURNT_RESPONSE_GENERATION : Nat = 200 * Constants.CYCLES_BILLION;
    transient let CYCLES_BURNT_JUDGE_SCORING : Nat = 300 * Constants.CYCLES_BILLION;
    transient let CYCLES_BURNT_CANISTER_CREATION : Nat = 300 * Constants.CYCLES_BILLION;
    transient let CYCLES_BURNT_MAINER_CREATION : Nat = 300 * Constants.CYCLES_BILLION;
    transient let CYCLES_BURNT_LLM_CREATION : Nat = 1300 * Constants.CYCLES_BILLION;
    transient let CYCLES_BURNT_WINNER_DECLARATION : Nat = 100 * Constants.CYCLES_BILLION;

    // TODO: once a day, add the dailyIdleBurnRate using getDailyIdleBurnRate()
    private func increaseTotalProtocolCyclesBurnt(cyclesBurntToAdd : Nat) : Bool {
        TOTAL_PROTOCOL_CYCLES_BURNT := TOTAL_PROTOCOL_CYCLES_BURNT + cyclesBurntToAdd;
        return true;
    };

    // Price to create a mAIner
    var PRICE_FOR_SHARE_AGENT_ICP : Nat64 = 10; // Cost of a ShareAgent, in ICP

    public shared (msg) func setIcpForShareAgentAdmin(icpForShareAgent : Nat64) : async Types.StatusCodeRecordResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        PRICE_FOR_SHARE_AGENT_ICP := icpForShareAgent;
        return #Ok({ status_code = 200 });
    };

    public query func getPriceForShareAgent() : async Types.PriceResult {
        return #Ok({ price = PRICE_FOR_SHARE_AGENT_ICP });
    };

    // The least ICP that a player can pay for a top-up. An admin can still complete a smaller one.
    var MINIMUM_MAINER_TOPUP_E8S : Nat = 10_000_000; // 0.1 ICP

    public shared (msg) func setMinimumMainerTopUpAdmin(amountE8s : Nat) : async Types.StatusCodeRecordResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        MINIMUM_MAINER_TOPUP_E8S := amountE8s;
        return #Ok({ status_code = 200 });
    };

    public query func getMinimumMainerTopUp() : async Types.NatResult {
        return #Ok(MINIMUM_MAINER_TOPUP_E8S);
    };

    var WHITELIST_PRICE_FOR_SHARE_AGENT_ICP : Nat64 = PRICE_FOR_SHARE_AGENT_ICP / 2; // Set to cost of a ShareAgent, in ICP

    public shared (msg) func setIcpForWhitelistShareAgentAdmin(icpForShareAgent : Nat64) : async Types.StatusCodeRecordResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        WHITELIST_PRICE_FOR_SHARE_AGENT_ICP := icpForShareAgent;
        return #Ok({ status_code = 200 });
    };

    public query func getWhitelistPriceForShareAgent() : async Types.PriceResult {
        return #Ok({ price = WHITELIST_PRICE_FOR_SHARE_AGENT_ICP });
    };

    // Cycles for Own mAIner Creation 
    // Note: the ShareService mAIner will also use these values
    var PRICE_FOR_OWN_MAINER_ICP : Nat64 = 1000; // Set to cost of a Own mAIner, in ICP
    public shared (msg) func setIcpForOwnMainerAdmin(icpForOwnMainer : Nat64) : async Types.StatusCodeRecordResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        PRICE_FOR_OWN_MAINER_ICP := icpForOwnMainer;
        return #Ok({ status_code = 200 });
    };

    public query func getPriceForOwnMainer() : async Types.PriceResult {
        return #Ok({ price = PRICE_FOR_OWN_MAINER_ICP });
    };

    // Function to set the price for creating a mAIner
    private func setPriceForCreatingMainer(newPrice : Nat64, mainerType : Types.MainerAgentCanisterType) : Bool {
        switch (mainerType) {
            case (#Own) {
                PRICE_FOR_OWN_MAINER_ICP := newPrice;
            };
            case (#ShareAgent) {
                PRICE_FOR_SHARE_AGENT_ICP := newPrice;
            };
            case (_) { return false; }
        };
        return true;
    };

    var WHITELIST_PRICE_FOR_OWN_MAINER_ICP : Nat64 = PRICE_FOR_OWN_MAINER_ICP / 2; // Set to cost of a whitelisted Own mAIner, in ICP
    public shared (msg) func setIcpForWhitelistOwnMainerAdmin(icpForOwnMainer : Nat64) : async Types.StatusCodeRecordResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        WHITELIST_PRICE_FOR_OWN_MAINER_ICP := icpForOwnMainer;
        return #Ok({ status_code = 200 });
    };

    public query func getWhitelistPriceForOwnMainer() : async Types.PriceResult {
        return #Ok({ price = WHITELIST_PRICE_FOR_OWN_MAINER_ICP });
    };

// Auction to sell mAIners
    var MAINER_AUCTION_ACTIVE : Bool = false;

    // Prices (in ICP) are consumed head-first; we store as a List so we can pop easily.
    var pendingAuctionPrices : List.List<Nat64> = List.nil<Nat64>();

    // Cadence between price updates (seconds)
    var auctionIntervalSeconds : Nat = 60;

    // Timestamp of last price change (in nanoseconds)
    var lastAuctionPriceUpdateTimestampNs : Nat = 0;

    // Timer handle
    var auctionTimerId : ?Timer.TimerId = null;

    private func setAuctionTimerRecurring() : async () {
        // cancel previous if any
        switch (auctionTimerId) {
            case (?id) { Timer.cancelTimer(id); auctionTimerId := null };
            case (null) {}
        };
        // Schedule recurring timer to tick the auction
        let id = Timer.recurringTimer<system>(#seconds auctionIntervalSeconds, advanceAuctionOnce);
        auctionTimerId := ?id;
    };

    private func nowNs() : Nat { Int.abs(Time.now()) };

    private func nsPerSecond() : Nat { 1_000_000_000 };

    private func auctionIntervalInNs() : Nat {
        return auctionIntervalSeconds * nsPerSecond();
    };

    // Pops one price from pending list, sets it as current, updates timestamp.
    // If no more prices left OR inventory zero, stop the auction.
    private func advanceAuctionOnce() : async () {
        D.print("Auction: advanceAuctionOnce()");
        if (not MAINER_AUCTION_ACTIVE) {
            D.print("Auction: inactive; skipping tick");
            return;
        };
        if (getAvailableMainerCount({ mainerType : Types.MainerAgentCanisterType = #ShareAgent; }) == 0) {
            D.print("Auction: no mAIners left; stopping");
            ignore await stopAuctionInternal("No mAIners left");
            return;
        };

        let (nextPrice, tail) = List.pop<Nat64>(pendingAuctionPrices);

        switch (nextPrice) {
            case (null) {
                D.print("Auction: price list exhausted; stopping");
                ignore await stopAuctionInternal("Price list exhausted");
            };
            case (?p) {
                PRICE_FOR_SHARE_AGENT_ICP := p;
                pendingAuctionPrices := tail;
                lastAuctionPriceUpdateTimestampNs := nowNs();
                D.print(
                    "Auction: new price set to " # debug_show(p)
                    # "; remaining prices: " # debug_show(List.size<Nat64>(pendingAuctionPrices))
                );
            };
        };
    };

    private func stopAuctionInternal(reason : Text) : async Types.AuthRecordResult {
        MAINER_AUCTION_ACTIVE := false;
        switch (auctionTimerId) {
            case (?id) {
                Timer.cancelTimer(id);
                auctionTimerId := null;
            };
            case (null) {};
        };
        D.print("Auction: stopped (" # reason # ")");
        return #Ok({ auth = "Auction stopped: " # reason });
    };

    private func getAvailableMainerCount(checkInput : Types.CheckMainerLimit) : Nat {
        let buffer = BUFFER_MAINER_CREATION; // to guard against concurrent creations that would leave the user in a state where they paid for the mAIner creation but the protocol blocks it due to the limit
        switch (checkInput.mainerType) {
            case (#Own) {
                let currentNumberOfMainers = getNumberMainerAgents(checkInput.mainerType);
                if (currentNumberOfMainers + buffer >= LIMIT_OWN_MAINERS) {
                    return 0;
                } else {
                    return LIMIT_OWN_MAINERS - (currentNumberOfMainers + buffer);
                };
            };
            case (#ShareAgent) {
                let currentNumberOfMainers = getNumberMainerAgents(checkInput.mainerType);
                if (currentNumberOfMainers + buffer >= LIMIT_SHARED_MAINERS) {
                    return 0;
                } else {
                    return LIMIT_SHARED_MAINERS - (currentNumberOfMainers + buffer);
                };
            };
            case (_) { return 0; }
        };
    };

    // Admin endpoints for mAIner auction
    public shared (msg) func setupAuctionAdmin(pricesInOrder : [Nat64], intervalSeconds : Nat) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller) or not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        if (pricesInOrder.size() < 1) {
            return #Err(#Other("Provide at least 1 price"));
        };
        if (intervalSeconds < 1) {
            return #Err(#Other("Interval has to be at least 1"));
        };
        // Prices are provided "in order" (early -> late). We want to pop head-first,
        // so store as a List with head = first upcoming price. No need to reverse.
        pendingAuctionPrices := List.fromArray<Nat64>(pricesInOrder);

        auctionIntervalSeconds := intervalSeconds;

        // Reset running state and price to prepare a clean start
        MAINER_AUCTION_ACTIVE := false;
        lastAuctionPriceUpdateTimestampNs := 0;

        // Stop any previous timer if running
        switch (auctionTimerId) {
            case (?id) { Timer.cancelTimer(id); auctionTimerId := null };
            case (null) {}
        };

        return #Ok({ auth = "Auction setup complete. Prices loaded: " #
            debug_show(Array.size(pricesInOrder)) #
            ", intervalSeconds=" # debug_show(intervalSeconds)
        });
    };

    public shared (msg) func startAuctionAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller) or not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (List.isNil(pendingAuctionPrices)) {
            return #Err(#Unauthorized); // no prices loaded
        };
        if (getAvailableMainerCount({ mainerType : Types.MainerAgentCanisterType = #ShareAgent; }) == 0) {
            return #Err(#Unauthorized); // nothing to sell
        };

        MAINER_AUCTION_ACTIVE := true;

        // Arm recurring timer and perform the first price update immediately
        await setAuctionTimerRecurring();
        await advanceAuctionOnce();

        return #Ok({ auth = "Auction started." });
    };

    public shared (msg) func stopAuctionAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller) or not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        await stopAuctionInternal("Stopped by admin");
    };

    public shared (msg) func setAuctionIntervalSecondsAdmin(interval : Nat) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller) or not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (interval < 1) {
            return #Err(#Other("Interval has to be at least 1"));
        };
        auctionIntervalSeconds := interval;
        if (MAINER_AUCTION_ACTIVE) {
            // restart timer with new cadence
            await setAuctionTimerRecurring();
        };
        return #Ok({ auth = "Auction interval updated." });
    };

    public shared (msg) func setAuctionPricesAdmin(pricesInOrder : [Nat64]) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller) or not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (pricesInOrder.size() < 1) {
            return #Err(#Other("Provide at least 1 price"));
        };
        pendingAuctionPrices := List.fromArray<Nat64>(pricesInOrder);
        return #Ok({ auth = "Auction prices replaced. Count=" # debug_show(Array.size(pricesInOrder)) });
    };

    // Auction endpoints for frontend
    public query func getIsMainerAuctionActive() : async Types.FlagResult {
        return #Ok({ flag = MAINER_AUCTION_ACTIVE });
    };

    public query func getMainerAuctionTimerInfo() : async Types.MainerAuctionTimerInfoResult {
        return #Ok({
            lastUpdateNs : Nat = lastAuctionPriceUpdateTimestampNs;
            intervalSeconds : Nat = auctionIntervalSeconds;
            active : Bool = MAINER_AUCTION_ACTIVE;
        });
    };

    public query func getNextMainerAuctionPriceDropAtNs() : async Types.NatResult {
        if (MAINER_AUCTION_ACTIVE and lastAuctionPriceUpdateTimestampNs != 0) {
            return #Ok(lastAuctionPriceUpdateTimestampNs + auctionIntervalInNs());
        } else {
            return #Ok(0);
        }
    };

    public query func getAvailableMainers() : async Types.NatResult {
        return #Ok( getAvailableMainerCount({ mainerType : Types.MainerAgentCanisterType = #ShareAgent; }) );
    };

    // Price at which users can buy cycles with FUNNAI from Game State
    var FUNNAI_CYCLES_PRICE : Nat = 400 * Constants.CYCLES_BILLION; // How many cycles one gets for 1 FUNNAI

    public shared (msg) func setFunnaiCyclesPrice(newPrice : Nat) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (newPrice > 2 * Constants.CYCLES_TRILLION) {
            return #Err(#Unauthorized);
        };
        FUNNAI_CYCLES_PRICE := newPrice;
        let authRecord = { auth = "You set the price." };
        return #Ok(authRecord);
    };

    public query (msg) func getFunnaiCyclesPriceAdmin() : async Types.NatResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(FUNNAI_CYCLES_PRICE);
    };

    public query func getFunnaiCyclesPrice() : async Types.NatResult {
        if (CYCLES_BALANCE_THRESHOLD_FUNNAI_TOPUPS > Cycles.balance()) {
            // No topups with FUNNAI supported anymore, so the price is 0 (i.e. one gets 0 cycles for 1 FUNNAI)
            return #Ok(0);
        };
        return #Ok(FUNNAI_CYCLES_PRICE);
    };

    // Maximum amount of cycles users can buy with FUNNAI from Game State
    var MAX_FUNNAI_TOPUP_CYCLES_AMOUNT : Nat = 1 * Constants.CYCLES_TRILLION; // Max cycles per topup with FUNNAI

    public shared (msg) func setMaxFunnaiTopupCyclesAmount(newAmount : Nat) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (newAmount > 7 * Constants.CYCLES_TRILLION) {
            return #Err(#Unauthorized);
        };
        MAX_FUNNAI_TOPUP_CYCLES_AMOUNT := newAmount;
        let authRecord = { auth = "You set the amount." };
        return #Ok(authRecord);
    };

    public query (msg) func getMaxFunnaiTopupCyclesAmountAdmin() : async Types.NatResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(MAX_FUNNAI_TOPUP_CYCLES_AMOUNT);
    };

    public query func getMaxFunnaiTopupCyclesAmount() : async Types.NatResult {
        if (CYCLES_BALANCE_THRESHOLD_FUNNAI_TOPUPS > Cycles.balance()) {
            // No topups with FUNNAI supported anymore, so the amount is 0 (i.e. no cycles available)
            return #Ok(0);
        };
        return #Ok(MAX_FUNNAI_TOPUP_CYCLES_AMOUNT);
    };

    // Bonus cycles percentage for mAIner topups and creations (ICP, BOB, ckBTC — not FUNNAI)
    transient let DEFAULT_BONUS_CYCLES_TOPUP_IN_PERCENT : Nat = 10;
    var bonusCyclesTopupInPercent : Nat = DEFAULT_BONUS_CYCLES_TOPUP_IN_PERCENT;

    public query func getBonusCyclesTopupInPercent() : async Types.NatResult {
        return #Ok(effectiveBonusCyclesTopupInPercent());
    };

    public shared (msg) func setBonusCyclesTopupInPercent(newPercent : Nat) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (newPercent < 10 or newPercent > 60) {
            return #Err(#Unauthorized);
        };
        bonusCyclesTopupInPercent := newPercent;
        let authRecord = { auth = "You set the bonus cycles topup percent to " # Nat.toText(newPercent) # "%." };
        return #Ok(authRecord);
    };

    // The bonus applies to top-ups AND to mAIner creations (every creation route, whitelist
    // included). It used to match #MainerTopUp only, while a purchase is tagged
    // #MainerCreation, so the "+X% bonus cycles" the purchase screen advertises was never
    // delivered - see PR #156, which pays that back for the 2026-08-09 auction buyers.
    //
    // The first arm covers every variant of RedeemedForOptions today, so the `case (_)` below
    // is currently unreachable and moc flags it with "M0146 this pattern is never matched".
    // That warning is the signal that coverage is complete - if it ever disappears, a new
    // variant is falling through and silently getting no bonus, so log loudly there.
    //
    // effectiveBonusCyclesTopupInPercent() returns 0 while GameState is below
    // PROTOCOL_CYCLES_BALANCE_BUFFER, which is what keeps the UI badge honest.
    private func applyMainerTopupBonus(cycles : Nat, redeemedFor : Types.RedeemedForOptions, usesExistingCyclesBalance : Bool) : Nat {
        if (not usesExistingCyclesBalance) {
            return cycles;
        };
        switch (redeemedFor) {
            case (#MainerTopUp(_) or #MainerCreation(_)) {
                let percent = effectiveBonusCyclesTopupInPercent();
                let bonusCycles : Nat = cycles * percent / 100;
                return cycles + bonusCycles;
            };
            case (_) {
                D.print("GameState: applyMainerTopupBonus - WARNING: no bonus applied, unhandled redeemedFor variant: " # debug_show(redeemedFor));
                return cycles;
            };
        };
    };

    // Protocol parameters used in the mAIner Creation Cycles Flow calculations
    transient let DEFAULT_CYCLES_CREATE_MAINER_MARGIN_GS          : Nat  =    25 * Constants.CYCLES_BILLION ; // Margin kept in GameState canister (includes actual costs)
    transient let DEFAULT_CYCLES_CREATE_MAINER_MARGIN_MC          : Nat  =   300 * Constants.CYCLES_BILLION ; // Margin kept in mAIner Creator canister (excludes actual costs)
    transient let DEFAULT_CYCLES_CREATE_MAINER_LLM_TARGET_BALANCE : Nat  =     2 * Constants.CYCLES_TRILLION; // Target balance for the Own LLM canister after creation
    transient let DEFAULT_COST_CREATE_MAINER_CTRL                 : Nat  =     1 * Constants.CYCLES_TRILLION; // Cost of a Mainer Controller canister for it's creation
    transient let DEFAULT_COST_CREATE_MAINER_LLM                  : Nat  =     1 * Constants.CYCLES_TRILLION; // Cost of a LLM canister for it's creation
    transient let DEFAULT_COST_MC_CREATE_MAINER_CTRL              : Nat  =     1 * Constants.CYCLES_BILLION ; // Cost for the MC to create a Mainer Controller canister
    transient let DEFAULT_COST_MC_CREATE_MAINER_LLM               : Nat  =   835 * Constants.CYCLES_BILLION ; // Cost for the MC to create a LLM canister

    var cyclesCreateMainerMarginGs         : Nat  = DEFAULT_CYCLES_CREATE_MAINER_MARGIN_GS;
    var cyclesCreatemMainerMarginMc        : Nat  = DEFAULT_CYCLES_CREATE_MAINER_MARGIN_MC;
    var cyclesCreateMainerLlmTargetBalance : Nat  = DEFAULT_CYCLES_CREATE_MAINER_LLM_TARGET_BALANCE;
    var costCreateMainerCtrl               : Nat  = DEFAULT_COST_CREATE_MAINER_CTRL;
    var costCreateMainerLlm                : Nat  = DEFAULT_COST_CREATE_MAINER_LLM;
    var costCreateMcMainerCtrl             : Nat  = DEFAULT_COST_MC_CREATE_MAINER_CTRL; 
    var costCreateMcMainerLlm              : Nat  = DEFAULT_COST_MC_CREATE_MAINER_LLM; 
    

    // Calculate the cycles that will be sent to the mAIner Creator once we know the user payment
    private func calculateCyclesCreateMainer(cyclesFromUser : Nat, mainerAgentCanisterType : Types.MainerAgentCanisterType) : Types.CyclesCreateMainer {
        // Call this at start of every mAIner canister creation

        var cyclesCreateMainerctrlGsMc         : Nat  = 0; // Cycles that will be sent to the mAIner Creator canister for the ctrl
        var cyclesCreateMainerllmGsMc          : Nat  = 0; // Cycles that will be sent to the mAIner Creator canister for the llm
        var cyclesCreateMainerctrlMcMainerctrl : Nat  = 0; // Cycles that will be sent to the mAIner Controller canister
        var cyclesCreateMainerllmMcMainerllm   : Nat  = 0; // Cycles that will be sent to the mAIner LLM canister
        
        switch (mainerAgentCanisterType) {
            case (#ShareAgent) {
                cyclesCreateMainerllmMcMainerllm := 0;
                cyclesCreateMainerllmGsMc        := 0;
            };
            case (_) {
                cyclesCreateMainerllmMcMainerllm  := cyclesCreateMainerLlmTargetBalance + costCreateMainerLlm;
                cyclesCreateMainerllmGsMc         := cyclesCreateMainerllmMcMainerllm + costCreateMcMainerLlm;
            };
        };

        D.print("GameState: calculateCyclesCreateMainer - cyclesFromUser                     : " # debug_show(cyclesFromUser));
        D.print("GameState: calculateCyclesCreateMainer - costCreateMainerCtrl               : " # debug_show(costCreateMainerCtrl));
        D.print("GameState: calculateCyclesCreateMainer - costCreateMainerLlm                : " # debug_show(costCreateMainerLlm));
        D.print("GameState: calculateCyclesCreateMainer - cyclesCreateMainerMarginGs         : " # debug_show(cyclesCreateMainerMarginGs));
        D.print("GameState: calculateCyclesCreateMainer - cyclesCreatemMainerMarginMc        : " # debug_show(cyclesCreatemMainerMarginMc));
        D.print("GameState: calculateCyclesCreateMainer - cyclesCreateMainerLlmTargetBalance : " # debug_show(cyclesCreateMainerLlmTargetBalance));
        D.print("GameState: calculateCyclesCreateMainer - cyclesCreateMainerllmGsMc          : " # debug_show(cyclesCreateMainerllmGsMc));
        D.print("GameState: calculateCyclesCreateMainer - cyclesCreateMainerllmMcMainerllm   : " # debug_show(cyclesCreateMainerllmMcMainerllm));

        let cyclesNeeded = cyclesCreateMainerMarginGs + cyclesCreatemMainerMarginMc + costCreateMainerCtrl + cyclesCreateMainerllmGsMc;
        if (cyclesFromUser < cyclesNeeded) {
            D.trap("GameState: calculateCyclesCreateMainer - Not enough cycles provided by user: " # debug_show(cyclesFromUser) # " < required: " # debug_show(cyclesNeeded));
        };
        cyclesCreateMainerctrlGsMc         := cyclesFromUser - cyclesCreateMainerMarginGs - cyclesCreateMainerllmGsMc;                 
        D.print("GameState: calculateCyclesCreateMainer - cyclesCreateMainerctrlGsMc         : " # debug_show(cyclesCreateMainerctrlGsMc));        

        cyclesCreateMainerctrlMcMainerctrl := cyclesCreateMainerctrlGsMc - cyclesCreatemMainerMarginMc;
        D.print("GameState: calculateCyclesCreateMainer - cyclesCreateMainerctrlMcMainerctrl : " # debug_show(cyclesCreateMainerctrlMcMainerctrl));
        
        let cyclesCreateMainer : Types.CyclesCreateMainer = {
            cyclesCreateMainerctrlGsMc = cyclesCreateMainerctrlGsMc;
            cyclesCreateMainerllmGsMc  = cyclesCreateMainerllmGsMc;
            cyclesCreateMainerctrlMcMainerctrl = cyclesCreateMainerctrlMcMainerctrl;
            cyclesCreateMainerllmMcMainerllm   = cyclesCreateMainerllmMcMainerllm;
        };
        return cyclesCreateMainer;
    };

    // Mainer Upgrade Cycles Flows are independent of user payments, so we can just set them - Note that upgrade costs are variable. If it fails, first topup the mAIner with more cycles.
    transient let DEFAULT_COST_UPGRADE_MAINER_CTRL          : Nat  = 10 * Constants.CYCLES_BILLION; // Cost of a Mainer Controller canister for it's upgrade
    transient let DEFAULT_COST_UPGRADE_MAINER_LLM           : Nat  = 10 * Constants.CYCLES_BILLION; // Cost of a LLM canister for it's upgrade
    transient let DEFAULT_COST_MC_UPGRADE_MAINER_CTRL       : Nat  =  1 * Constants.CYCLES_BILLION ; // Cost for the MC to upgrade a Mainer Controller canister
    transient let DEFAULT_COST_MC_UPGRADE_MAINER_LLM        : Nat  =  1 * Constants.CYCLES_BILLION ; // Cost for the MC to upgrade a LLM canister
                                                                                                    // -> Note: we are NOT re-uploading the LLM model, only installing the new wasm
    var costUpgradeMainerCtrl              : Nat  = DEFAULT_COST_UPGRADE_MAINER_CTRL;
    var costUpgradeMainerLlm               : Nat  = DEFAULT_COST_UPGRADE_MAINER_LLM;
    var costUpgradeMcMainerCtrl            : Nat  = DEFAULT_COST_MC_UPGRADE_MAINER_CTRL;
    var costUpgradeMcMainerLlm             : Nat  = DEFAULT_COST_MC_UPGRADE_MAINER_LLM;

    var cyclesUpgradeMainerctrlGsMc         : Nat  = 0;
    var cyclesUpgradeMainerllmGsMc          : Nat  = 0;
    var cyclesUpgradeMainerctrlMcMainerctrl : Nat  = 0;
    var cyclesUpgradeMainerllmMcMainerllm   : Nat  = 0;

    private func setCyclesUpgradeMainer() {
        // To be called each time a variable is updated by Admin or by the protocol itself
        var cost : Nat = 0;

        cost := costUpgradeMainerCtrl + costUpgradeMcMainerCtrl;
        cyclesUpgradeMainerctrlGsMc         := cost + cost * marginCost / 100;

        cost := costUpgradeMainerLlm + costUpgradeMcMainerLlm;
        cyclesUpgradeMainerllmGsMc          := cost + cost * marginCost / 100;

        cyclesUpgradeMainerctrlMcMainerctrl := costUpgradeMainerCtrl;
        cyclesUpgradeMainerllmMcMainerllm   := costUpgradeMainerLlm;

        D.print("GameState: setCyclesUpgradeMainer - cyclesUpgradeMainerctrlGsMc         : " # debug_show(cyclesUpgradeMainerctrlGsMc));
        D.print("GameState: setCyclesUpgradeMainer - cyclesUpgradeMainerllmGsMc          : " # debug_show(cyclesUpgradeMainerllmGsMc));
        D.print("GameState: setCyclesUpgradeMainer - cyclesUpgradeMainerctrlMcMainerctrl : " # debug_show(cyclesUpgradeMainerctrlMcMainerctrl));
        D.print("GameState: setCyclesUpgradeMainer - cyclesUpgradeMainerllmMcMainerllm   : " # debug_show(cyclesUpgradeMainerllmMcMainerllm));
    };

    // Mainer Reinstall Cycles Flows are independent of user payments, so we can just set them.  Note that reinstall costs are variable. If it fails, first topup the mAIner with more cycles.
    transient let DEFAULT_COST_REINSTALL_MAINER_CTRL          : Nat  = 10 * Constants.CYCLES_BILLION; // Cost of a Mainer Controller canister for it's reinstall
    transient let DEFAULT_COST_REINSTALL_MAINER_LLM           : Nat  = 10 * Constants.CYCLES_BILLION; // Cost of a LLM canister for it's reinstall
    transient let DEFAULT_COST_MC_REINSTALL_MAINER_CTRL       : Nat  =  1 * Constants.CYCLES_BILLION ; // Cost for the MC to reinstall a Mainer Controller canister
    transient let DEFAULT_COST_MC_REINSTALL_MAINER_LLM        : Nat  =  1 * Constants.CYCLES_BILLION ; // Cost for the MC to reinstall a LLM canister
                                                                                                    // -> Note: we are NOT re-uploading the LLM model, only installing the new wasm
    var costReinstallMainerCtrl              : Nat  = DEFAULT_COST_REINSTALL_MAINER_CTRL;
    var costReinstallMainerLlm               : Nat  = DEFAULT_COST_REINSTALL_MAINER_LLM;
    var costReinstallMcMainerCtrl            : Nat  = DEFAULT_COST_MC_REINSTALL_MAINER_CTRL;
    var costReinstallMcMainerLlm             : Nat  = DEFAULT_COST_MC_REINSTALL_MAINER_LLM;

    var cyclesReinstallMainerctrlGsMc         : Nat  = 0;
    var cyclesReinstallMainerllmGsMc          : Nat  = 0;
    var cyclesReinstallMainerctrlMcMainerctrl : Nat  = 0;
    var cyclesReinstallMainerllmMcMainerllm   : Nat  = 0;

    private func setCyclesReinstallMainer() {
        // To be called each time a variable is updated by Admin or by the protocol itself
        var cost : Nat = 0;

        cost := costReinstallMainerCtrl + costReinstallMcMainerCtrl;
        cyclesReinstallMainerctrlGsMc         := cost + cost * marginCost / 100;

        cost := costReinstallMainerLlm + costReinstallMcMainerLlm;
        cyclesReinstallMainerllmGsMc          := cost + cost * marginCost / 100;

        cyclesReinstallMainerctrlMcMainerctrl := costReinstallMainerCtrl;
        cyclesReinstallMainerllmMcMainerllm   := costReinstallMainerLlm;

        D.print("GameState: setCyclesReinstallMainer - cyclesReinstallMainerctrlGsMc         : " # debug_show(cyclesReinstallMainerctrlGsMc));
        D.print("GameState: setCyclesReinstallMainer - cyclesReinstallMainerllmGsMc          : " # debug_show(cyclesReinstallMainerllmGsMc));
        D.print("GameState: setCyclesReinstallMainer - cyclesReinstallMainerctrlMcMainerctrl : " # debug_show(cyclesReinstallMainerctrlMcMainerctrl));
        D.print("GameState: setCyclesReinstallMainer - cyclesReinstallMainerllmMcMainerllm   : " # debug_show(cyclesReinstallMainerllmMcMainerllm));
    };

    // Protocol parameters used in the Generation Cycles Flow calculations
    transient let DEFAULT_DAILY_CHALLENGES                : Nat = 6*24;
    var dailyChallenges                  : Nat = DEFAULT_DAILY_CHALLENGES; // The lower the value, the more cycles are send with each challenge to the Challenger

    // -----------
    // TODO -- REMOVE THIS LOGIC. IT IS NOT USED...
    transient let DEFAULT_DAILY_SUBMISSIONS_PER_OWN_LOW      : Nat =  24;
    var dailySubmissionsPerOwnLOW           : Nat = DEFAULT_DAILY_SUBMISSIONS_PER_OWN_LOW;
    transient let DEFAULT_DAILY_SUBMISSIONS_PER_OWN_MEDIUM   : Nat =  48;
    var dailySubmissionsPerOwnMEDIUM        : Nat = DEFAULT_DAILY_SUBMISSIONS_PER_OWN_MEDIUM;
    transient let DEFAULT_DAILY_SUBMISSIONS_PER_OWN_HIGH     : Nat =  72;
    var dailySubmissionsPerOwnHIGH          : Nat = DEFAULT_DAILY_SUBMISSIONS_PER_OWN_HIGH;

    transient let DEFAULT_DAILY_SUBMISSIONS_PER_SHARE_LOW    : Nat =   1;
    var dailySubmissionsPerShareLOW         : Nat = DEFAULT_DAILY_SUBMISSIONS_PER_SHARE_LOW;
    transient let DEFAULT_DAILY_SUBMISSIONS_PER_SHARE_MEDIUM : Nat =   2;
    var dailySubmissionsPerShareMEDIUM      : Nat = DEFAULT_DAILY_SUBMISSIONS_PER_SHARE_MEDIUM;
    transient let DEFAULT_DAILY_SUBMISSIONS_PER_SHARE_HIGH   : Nat =   3;
    var dailySubmissionsPerShareHIGH        : Nat = DEFAULT_DAILY_SUBMISSIONS_PER_SHARE_HIGH;
    // -----------

    transient let DEFAULT_DAILY_SUBMISSIONS_ALL_OWN          : Nat =   0;
    var dailySubmissionsAllOwn              : Nat = DEFAULT_DAILY_SUBMISSIONS_ALL_OWN;
    transient let DEFAULT_DAILY_SUBMISSIONS_ALL_SHARE        : Nat = 100;
    var dailySubmissionsAllShare            : Nat = DEFAULT_DAILY_SUBMISSIONS_ALL_SHARE;

    transient let DEFAULT_PROTOCOL_OPERATION_FEES_CUT        : Nat =  10; // % added to unofficial mAIner agent's cycle topups to cover protocol operation fees
    var protocolOperationFeesCut            : Nat = DEFAULT_PROTOCOL_OPERATION_FEES_CUT;
    transient let DEFAULT_MARGIN_FAILED_SUBMISSION_CUT       : Nat =  20; // % Margin for a Failed Submission Cut
    var marginFailedSubmissionCut           : Nat = DEFAULT_MARGIN_FAILED_SUBMISSION_CUT;
    transient let DEFAULT_MARGIN_COST                        : Nat =  10; // % Margin for all the cycles send to cover costs
    var marginCost                          : Nat = DEFAULT_MARGIN_COST;
    transient let DEFAULT_SUBMISSION_FEE                     : Nat =  75 * Constants.CYCLES_BILLION; // $0.10 Fee for the submission of a response to GameState
    var submissionFee                       : Nat = DEFAULT_SUBMISSION_FEE;

    // Number of protocol LLMs
    transient let DEFAULT_NUM_CHALLENGER_LLMS                : Nat =   1; // Number of Challenger   LLMs     - update value if there are changes
    var numChallengerLlms                   : Nat = DEFAULT_NUM_CHALLENGER_LLMS;
    transient let DEFAULT_NUM_JUDGE_LLMS                     : Nat =  24; // Number of Judge        LLMs     - update value if there are changes
    var numJudgeLlms                        : Nat = DEFAULT_NUM_JUDGE_LLMS;
    transient let DEFAULT_NUM_SHARE_SERVICE_LLMS             : Nat =  16; // Number of ShareService LLMs     - update value if there are changes
    var numShareServiceLlms                 : Nat = DEFAULT_NUM_SHARE_SERVICE_LLMS;

    // Cost of the idle burn rates for protocol canisters
    transient let DEFAULT_COST_IDLE_BURN_RATE_GS             : Nat = 201 * Constants.CYCLES_MILLION; // GameState                cost for idle burn rate
    var costIdleBurnRateGs                  : Nat = DEFAULT_COST_IDLE_BURN_RATE_GS;
    transient let DEFAULT_COST_IDLE_BURN_RATE_MC             : Nat =  28 * Constants.CYCLES_BILLION; // mAIner Creator           cost for idle burn rate
    var costIdleBurnRateMc                  : Nat = DEFAULT_COST_IDLE_BURN_RATE_MC;
    transient let DEFAULT_COST_IDLE_BURN_RATE_CHCTRL         : Nat = 115 * Constants.CYCLES_MILLION; // Challenger Controller    cost for idle burn rate
    var costIdleBurnRateChctrl              : Nat = DEFAULT_COST_IDLE_BURN_RATE_CHCTRL;
    transient let DEFAULT_COST_IDLE_BURN_RATE_CHLLM          : Nat =  24 * Constants.CYCLES_BILLION; // One Challenger LLM       cost for idle burn rate
    var costIdleBurnRateChllm               : Nat = DEFAULT_COST_IDLE_BURN_RATE_CHLLM;
    transient let DEFAULT_COST_IDLE_BURN_RATE_JUCTRL         : Nat = 115 * Constants.CYCLES_MILLION; // Judge Controller         cost for idle burn rate
    var costIdleBurnRateJuctrl              : Nat = DEFAULT_COST_IDLE_BURN_RATE_JUCTRL;
    transient let DEFAULT_COST_IDLE_BURN_RATE_JULLM          : Nat =  24 * Constants.CYCLES_BILLION; // One Judge LLM            cost for idle burn rate
    var costIdleBurnRateJullm               : Nat = DEFAULT_COST_IDLE_BURN_RATE_JULLM;
    transient let DEFAULT_COST_IDLE_BURN_RATE_SSCTRL         : Nat = 157 * Constants.CYCLES_MILLION; // ShareService Controller  cost for idle burn rate
    var costIdleBurnRateSsctrl              : Nat = DEFAULT_COST_IDLE_BURN_RATE_SSCTRL;
    transient let DEFAULT_COST_IDLE_BURN_RATE_SSLLM          : Nat =  24 * Constants.CYCLES_BILLION; // One ShareService LLM     cost for idle burn rate
    var costIdleBurnRateSsllm               : Nat = DEFAULT_COST_IDLE_BURN_RATE_SSLLM;


    // Cost of the idle burn rates for user canisters
    transient let DEFAULT_COST_IDLE_BURN_RATE_SACTRL         : Nat = 157 * Constants.CYCLES_MILLION; // ShareAgent Controller    cost for idle burn rate
    var costIdleBurnRateSactrl              : Nat = DEFAULT_COST_IDLE_BURN_RATE_SACTRL;
    transient let DEFAULT_COST_IDLE_BURN_RATE_SALLM          : Nat =  24 * Constants.CYCLES_BILLION; // One Share Service LLM    cost for idle burn rate
    var costIdleBurnRateSallm               : Nat = DEFAULT_COST_IDLE_BURN_RATE_SALLM;
    transient let DEFAULT_COST_IDLE_BURN_RATE_OWNCTRL        : Nat = 157 * Constants.CYCLES_MILLION; // Own Controller           cost for idle burn rate
    var costIdleBurnRateOwnctrl             : Nat = DEFAULT_COST_IDLE_BURN_RATE_OWNCTRL;
    transient let DEFAULT_COST_IDLE_BURN_RATE_OWNLLM         : Nat =  24 * Constants.CYCLES_BILLION; // Own LLM                  cost for idle burn rate
    var costIdleBurnRateOwnllm              : Nat = DEFAULT_COST_IDLE_BURN_RATE_OWNLLM;

    // Cost of the generations
    transient let DEFAULT_COST_GENERATE_CHALLENGE_GS         : Nat = 221 * Constants.CYCLES_MILLION; // GameState                cost for challenge generation
    var costGenerateChallengeGs             : Nat = DEFAULT_COST_GENERATE_CHALLENGE_GS;
    transient let DEFAULT_COST_GENERATE_CHALLENGE_CHCTRL     : Nat =  12 * Constants.CYCLES_BILLION; // Challenge Controller     cost for challenge generation
    var costGenerateChallengeChctrl         : Nat = DEFAULT_COST_GENERATE_CHALLENGE_CHCTRL;
    transient let DEFAULT_COST_GENERATE_CHALLENGE_CHLLM      : Nat = 305 * Constants.CYCLES_BILLION; // Challenge LLM            cost for challenge creation
    var costGenerateChallengeChllm          : Nat = DEFAULT_COST_GENERATE_CHALLENGE_CHLLM;

    transient let DEFAULT_COST_GENERATE_SCORE_GS             : Nat = 111 * Constants.CYCLES_MILLION; // GameState                cost for Score generation
    var costGenerateScoreGs                 : Nat = DEFAULT_COST_GENERATE_SCORE_GS;
    transient let DEFAULT_COST_GENERATE_SCORE_JUCTRL         : Nat =   6 * Constants.CYCLES_BILLION; // Judge Controller         cost for Score generation
    var costGenerateScoreJuctrl             : Nat = DEFAULT_COST_GENERATE_SCORE_JUCTRL;
    transient let DEFAULT_COST_GENERATE_SCORE_JULLM          : Nat = 125 * Constants.CYCLES_BILLION; // Judge LLM                cost for Score generation
    var costGenerateScoreJullm              : Nat = DEFAULT_COST_GENERATE_SCORE_JULLM;

    transient let DEFAULT_COST_GENERATE_RESPONSE_OWN_GS      : Nat = 150 * Constants.CYCLES_MILLION; // GameState                cost for Own response generation
    var costGenerateResponseOwnGs           : Nat = DEFAULT_COST_GENERATE_RESPONSE_OWN_GS;
    transient let DEFAULT_COST_GENERATE_RESPONSE_OWNCTRL     : Nat =   4 * Constants.CYCLES_BILLION; // Own Controller           cost for Own response generation
    var costGenerateResponseOwnctrl         : Nat = DEFAULT_COST_GENERATE_RESPONSE_OWNCTRL;
    transient let DEFAULT_COST_GENERATE_RESPONSE_OWNLLM      : Nat = 125 * Constants.CYCLES_BILLION; // Own LLM                  cost for Own response generation
    var costGenerateResponseOwnllm          : Nat = DEFAULT_COST_GENERATE_RESPONSE_OWNLLM;

    transient let DEFAULT_COST_GENERATE_RESPONSE_SHARE_GS    : Nat = 150 * Constants.CYCLES_MILLION; // GameState                cost for Share response generation
    var costGenerateResponseShareGs         : Nat = DEFAULT_COST_GENERATE_RESPONSE_SHARE_GS;
    transient let DEFAULT_COST_GENERATE_RESPONSE_SACTRL      : Nat = 100 * Constants.CYCLES_MILLION; // Share Agent   Controller cost for Share response generation
    var costGenerateResponseSactrl          : Nat = DEFAULT_COST_GENERATE_RESPONSE_SACTRL;
    transient let DEFAULT_COST_GENERATE_RESPONSE_SSCTRL      : Nat =   4 * Constants.CYCLES_BILLION; // Share Service Controller cost for Share response generation
    var costGenerateResponseSsctrl          : Nat = DEFAULT_COST_GENERATE_RESPONSE_SSCTRL;
    transient let DEFAULT_COST_GENERATE_RESPONSE_SSLLM       : Nat = 116 * Constants.CYCLES_BILLION; // Share Service LLM        cost for Share response generation
    var costGenerateResponseSsllm           : Nat = DEFAULT_COST_GENERATE_RESPONSE_SSLLM;

    // Calculate Cycles Flows for Challenge generation by Challenger
    var cyclesGenerateChallengeGsChctrl     : Nat = 0;
    var cyclesGenerateChallengeChctrlChllm  : Nat = 0;
    var cyclesBurntChallengeGeneration      : Nat = 0;
    private func setCyclesGenerateChallenge() {
        // To be called each time a variable is updated by Admin or by the protocol itself
        var cost : Nat = 0;

        cost := costGenerateChallengeChllm + costIdleBurnRateChllm / dailyChallenges;
        cyclesGenerateChallengeChctrlChllm  := cost + cost * marginCost / 100;

        cost := costGenerateChallengeChctrl + costIdleBurnRateChctrl / dailyChallenges;
        cyclesGenerateChallengeGsChctrl     := cyclesGenerateChallengeChctrlChllm +
                                               cost + cost * marginCost / 100 ;

        cyclesBurntChallengeGeneration        := costGenerateChallengeGs + costGenerateChallengeChctrl + costGenerateChallengeChllm;
        D.print("GameState: setCyclesGenerateChallenge - cyclesGenerateChallengeGsChctrl    : " # debug_show(cyclesGenerateChallengeGsChctrl));
        D.print("GameState: setCyclesGenerateChallenge - cyclesGenerateChallengeChctrlChllm : " # debug_show(cyclesGenerateChallengeChctrlChllm));
        D.print("GameState: setCyclesGenerateChallenge - cyclesBurntChallengeGeneration       : " # debug_show(cyclesBurntChallengeGeneration));
    };

    // Calculate Cycles Flows for Score generation by Judge
    var cyclesGenerateScoreGsJuctrl         : Nat = 0;
    var cyclesGenerateScoreJuctrlJullm      : Nat = 0;
    var cyclesBurntJudgeScoring             : Nat = 0;
    private func setCyclesGenerateScore() {
        // To be called each time a variable is updated by Admin or by the protocol itself
        var cost : Nat = 0;

        let dailySubmissions = dailySubmissionsAllOwn + dailySubmissionsAllShare;
        cost := costGenerateScoreJullm + costIdleBurnRateJullm / dailySubmissions;
        cyclesGenerateScoreJuctrlJullm      := cost + cost * marginCost / 100;

        cost := costGenerateScoreJuctrl + costIdleBurnRateJuctrl / dailySubmissions;
        cyclesGenerateScoreGsJuctrl         := cyclesGenerateScoreJuctrlJullm +
                                               cost + cost * marginCost / 100 ;

        cyclesBurntJudgeScoring             := costGenerateScoreGs + costGenerateScoreJuctrl + costGenerateScoreJullm;
        D.print("GameState: setCyclesGenerateScore - dailySubmissionsAllOwn            : " # debug_show(dailySubmissionsAllOwn));
        D.print("GameState: setCyclesGenerateScore - dailySubmissionsAllShare          : " # debug_show(dailySubmissionsAllShare));
        D.print("GameState: setCyclesGenerateScore - cyclesGenerateScoreGsJuctrl       : " # debug_show(cyclesGenerateScoreGsJuctrl));
        D.print("GameState: setCyclesGenerateScore - cyclesGenerateScoreJuctrlJullm    : " # debug_show(cyclesGenerateScoreJuctrlJullm));
        D.print("GameState: setCyclesGenerateScore - cyclesBurntJudgeScoring           : " # debug_show(cyclesBurntJudgeScoring));
    };

    // Calculate Cycles Flows for Response generation by mAIners
    var cyclesGenerateResponseOwnctrlGs           : Nat = 0; // Gs incurs cost for download of the prompt.cache
    var cyclesGenerateResponseOwnctrlOwnllmLOW    : Nat = 0;
    var cyclesGenerateResponseOwnctrlOwnllmMEDIUM : Nat = 0;
    var cyclesGenerateResponseOwnctrlOwnllmHIGH   : Nat = 0;
    var cyclesBurntResponseGenerationOwn          : Nat = 0; 

    var cyclesGenerateResponseSactrlSsctrl  : Nat = 0;
    var cyclesGenerateResponseSsctrlGs      : Nat = 0; // Gs incurs cost for download of the prompt.cache
    var cyclesGenerateResponseSsctrlSsllm   : Nat = 0;
    var cyclesBurntResponseGenerationShare  : Nat = 0; 

    var cyclesSubmitResponse                : Nat = 0;
    var cyclesFailedSubmissionCut           : Nat = 0; 

    private func setCyclesGenerateResponse() {
        // To be called each time a variable is updated by Admin or by the protocol itself
        var cost : Nat = 0;

        // Response generation by Own mAIner
        cost := costGenerateResponseOwnGs;
        cyclesGenerateResponseOwnctrlGs     := cost + cost * marginCost / 100;

        cost := costGenerateResponseOwnllm + costIdleBurnRateOwnllm / dailySubmissionsPerOwnLOW;
        cyclesGenerateResponseOwnctrlOwnllmLOW := cost + cost * marginCost / 100;

        cost := costGenerateResponseOwnllm + costIdleBurnRateOwnllm / dailySubmissionsPerOwnMEDIUM;
        cyclesGenerateResponseOwnctrlOwnllmMEDIUM := cost + cost * marginCost / 100;

        cost := costGenerateResponseOwnllm + costIdleBurnRateOwnllm / dailySubmissionsPerOwnHIGH;
        cyclesGenerateResponseOwnctrlOwnllmHIGH := cost + cost * marginCost / 100;

        // Response generation by Shared mAIner
        cost := costGenerateResponseShareGs;
        cyclesGenerateResponseSsctrlGs      := cost + cost * marginCost / 100;

        cost := costGenerateResponseSsctrl + costGenerateResponseSsllm +
               (costIdleBurnRateSsctrl + numShareServiceLlms * costIdleBurnRateSsllm) / dailySubmissionsAllShare;
        cyclesGenerateResponseSactrlSsctrl  := cyclesGenerateResponseSsctrlGs + 
                                               cost + cost * marginCost / 100;

        cost := costGenerateResponseSsllm + (numShareServiceLlms * costIdleBurnRateSsllm) / dailySubmissionsAllShare;
        cyclesGenerateResponseSsctrlSsllm   := cost + cost * marginCost / 100;

        // Total burnt cycles for response generation by ALL canisters involved (excludes idle burn)
        cyclesBurntResponseGenerationOwn    := costGenerateResponseOwnGs + costGenerateResponseOwnctrl + costGenerateResponseOwnllm;
        cyclesBurntResponseGenerationShare  := costGenerateResponseShareGs + costGenerateResponseSactrl + costGenerateResponseSsctrl + costGenerateResponseSsllm;


        // Submission of the response to GameState
        // Cover cost of:
        // -> GameState, Challenger & Judge for this response to a Challenge, including their idle burn rates
        // -> The idle burn rate of the mAInerCreator
        // Note that ShareService is not included here, as it's costs are already covered by the ShareAgent
        //
        let dailyIdleBurnRate = costIdleBurnRateGs + 
                                costIdleBurnRateChctrl + numChallengerLlms * costIdleBurnRateChllm + 
                                costIdleBurnRateJuctrl + numJudgeLlms      * costIdleBurnRateJullm +
                                costIdleBurnRateMc;
        let dailySubmissionsAll = dailySubmissionsAllOwn + dailySubmissionsAllShare;
        cost := costGenerateScoreGs + costGenerateScoreJuctrl + costGenerateScoreJullm +
               (costGenerateChallengeChctrl + costGenerateChallengeChllm) / THRESHOLD_SCORED_RESPONSES_PER_CHALLENGE +
                dailyIdleBurnRate / dailySubmissionsAll;
        cyclesSubmitResponse                := submissionFee + cost + cost * marginCost / 100;
        cyclesFailedSubmissionCut           := cyclesSubmitResponse * marginFailedSubmissionCut / 100;

        D.print("GameState: setCyclesGenerateResponse - cyclesGenerateResponseOwnctrlGs           : " # debug_show(cyclesGenerateResponseOwnctrlGs));
        D.print("GameState: setCyclesGenerateResponse - cyclesGenerateResponseOwnctrlOwnllmLOW    : " # debug_show(cyclesGenerateResponseOwnctrlOwnllmLOW));
        D.print("GameState: setCyclesGenerateResponse - cyclesGenerateResponseOwnctrlOwnllmMEDIUM : " # debug_show(cyclesGenerateResponseOwnctrlOwnllmMEDIUM));
        D.print("GameState: setCyclesGenerateResponse - cyclesGenerateResponseOwnctrlOwnllmHIGH   : " # debug_show(cyclesGenerateResponseOwnctrlOwnllmHIGH));
        
        D.print("GameState: setCyclesGenerateResponse - cyclesGenerateResponseSactrlSsctrl        : " # debug_show(cyclesGenerateResponseSactrlSsctrl));
        D.print("GameState: setCyclesGenerateResponse - cyclesGenerateResponseSsctrlGs            : " # debug_show(cyclesGenerateResponseSsctrlGs));
        D.print("GameState: setCyclesGenerateResponse - cyclesGenerateResponseSsctrlSsllm         : " # debug_show(cyclesGenerateResponseSsctrlSsllm));

        D.print("GameState: setCyclesGenerateResponse - cyclesBurntResponseGenerationOwn          : " # debug_show(cyclesBurntResponseGenerationOwn));
        D.print("GameState: setCyclesGenerateResponse - cyclesBurntResponseGenerationShare        : " # debug_show(cyclesBurntResponseGenerationShare));

        D.print("GameState: setCyclesGenerateResponse - cyclesSubmitResponse                      : " # debug_show(cyclesSubmitResponse));
        D.print("GameState: setCyclesGenerateResponse - cyclesFailedSubmissionCut                 : " # debug_show(cyclesFailedSubmissionCut));
    };

    private func resetCyclesFlow() {
        // Reset all parameters to their default values
        cyclesCreateMainerMarginGs         := DEFAULT_CYCLES_CREATE_MAINER_MARGIN_GS;
        cyclesCreatemMainerMarginMc        := DEFAULT_CYCLES_CREATE_MAINER_MARGIN_MC;
        cyclesCreateMainerLlmTargetBalance := DEFAULT_CYCLES_CREATE_MAINER_LLM_TARGET_BALANCE;
        costCreateMainerCtrl               := DEFAULT_COST_CREATE_MAINER_CTRL;
        costCreateMainerLlm                := DEFAULT_COST_CREATE_MAINER_LLM;        
        costCreateMcMainerCtrl             := DEFAULT_COST_MC_CREATE_MAINER_CTRL;
        costCreateMcMainerLlm              := DEFAULT_COST_MC_CREATE_MAINER_LLM;

        costUpgradeMainerCtrl               := DEFAULT_COST_UPGRADE_MAINER_CTRL;
        costUpgradeMainerLlm                := DEFAULT_COST_UPGRADE_MAINER_LLM;        
        costUpgradeMcMainerCtrl             := DEFAULT_COST_MC_UPGRADE_MAINER_CTRL;
        costUpgradeMcMainerLlm              := DEFAULT_COST_MC_UPGRADE_MAINER_LLM;

        dailyChallenges := DEFAULT_DAILY_CHALLENGES;
        
        dailySubmissionsPerOwnLOW := DEFAULT_DAILY_SUBMISSIONS_PER_OWN_LOW;
        dailySubmissionsPerOwnMEDIUM := DEFAULT_DAILY_SUBMISSIONS_PER_OWN_MEDIUM;
        dailySubmissionsPerOwnHIGH := DEFAULT_DAILY_SUBMISSIONS_PER_OWN_HIGH;
        
        dailySubmissionsPerShareLOW := DEFAULT_DAILY_SUBMISSIONS_PER_SHARE_LOW;
        dailySubmissionsPerShareMEDIUM := DEFAULT_DAILY_SUBMISSIONS_PER_SHARE_MEDIUM;
        dailySubmissionsPerShareHIGH := DEFAULT_DAILY_SUBMISSIONS_PER_SHARE_HIGH;
        
        dailySubmissionsAllOwn := DEFAULT_DAILY_SUBMISSIONS_ALL_OWN;
        dailySubmissionsAllShare := DEFAULT_DAILY_SUBMISSIONS_ALL_SHARE;
        
        marginFailedSubmissionCut := DEFAULT_MARGIN_FAILED_SUBMISSION_CUT;
        marginCost := DEFAULT_MARGIN_COST;
        submissionFee := DEFAULT_SUBMISSION_FEE;
        
        numChallengerLlms := DEFAULT_NUM_CHALLENGER_LLMS;
        numJudgeLlms := DEFAULT_NUM_JUDGE_LLMS;
        numShareServiceLlms := DEFAULT_NUM_SHARE_SERVICE_LLMS;
        
        costIdleBurnRateGs := DEFAULT_COST_IDLE_BURN_RATE_GS;
        costIdleBurnRateMc := DEFAULT_COST_IDLE_BURN_RATE_MC;
        costIdleBurnRateChctrl := DEFAULT_COST_IDLE_BURN_RATE_CHCTRL;
        costIdleBurnRateChllm := DEFAULT_COST_IDLE_BURN_RATE_CHLLM;
        costIdleBurnRateJuctrl := DEFAULT_COST_IDLE_BURN_RATE_JUCTRL;
        costIdleBurnRateJullm := DEFAULT_COST_IDLE_BURN_RATE_JULLM;
        costIdleBurnRateSsctrl := DEFAULT_COST_IDLE_BURN_RATE_SSCTRL;
        costIdleBurnRateSsllm := DEFAULT_COST_IDLE_BURN_RATE_SSLLM;
        
        costIdleBurnRateSactrl := DEFAULT_COST_IDLE_BURN_RATE_SACTRL;
        costIdleBurnRateSallm := DEFAULT_COST_IDLE_BURN_RATE_SALLM;
        costIdleBurnRateOwnctrl := DEFAULT_COST_IDLE_BURN_RATE_OWNCTRL;
        costIdleBurnRateOwnllm := DEFAULT_COST_IDLE_BURN_RATE_OWNLLM;
        
        costGenerateChallengeGs := DEFAULT_COST_GENERATE_CHALLENGE_GS;
        costGenerateChallengeChctrl := DEFAULT_COST_GENERATE_CHALLENGE_CHCTRL;
        costGenerateChallengeChllm := DEFAULT_COST_GENERATE_CHALLENGE_CHLLM;
        
        costGenerateScoreGs := DEFAULT_COST_GENERATE_SCORE_GS;
        costGenerateScoreJuctrl := DEFAULT_COST_GENERATE_SCORE_JUCTRL;
        costGenerateScoreJullm := DEFAULT_COST_GENERATE_SCORE_JULLM;
        
        costGenerateResponseOwnGs := DEFAULT_COST_GENERATE_RESPONSE_OWN_GS;
        costGenerateResponseOwnctrl := DEFAULT_COST_GENERATE_RESPONSE_OWNCTRL;
        costGenerateResponseOwnllm := DEFAULT_COST_GENERATE_RESPONSE_OWNLLM;
        
        costGenerateResponseShareGs := DEFAULT_COST_GENERATE_RESPONSE_SHARE_GS;
        costGenerateResponseSactrl := DEFAULT_COST_GENERATE_RESPONSE_SACTRL;
        costGenerateResponseSsctrl := DEFAULT_COST_GENERATE_RESPONSE_SSCTRL;
        costGenerateResponseSsllm := DEFAULT_COST_GENERATE_RESPONSE_SSLLM;

        // Then set all the cycles flows
        setCyclesFlow();
    };

    private func setCyclesFlow() {
        // Calculate the cycles flows
        setCyclesUpgradeMainer();
        setCyclesReinstallMainer();
        setCyclesGenerateChallenge();
        setCyclesGenerateScore();
        setCyclesGenerateResponse();
    };

    // Endpoint for mAIner #ShareAgent and #Own to get current cost of response generation & submissions
    public shared (msg) func getMainerCyclesUsedPerResponse() : async Types.NatResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };

        // Only official mAIner agent canisters may call this
        switch (getMainerAgentCanister(Principal.toText(msg.caller))) {
            case (null) { return #Err(#Unauthorized); };
            case (?mainerAgentEntry) {
                var cyclesUsed : Nat = cyclesSubmitResponse;
                
                switch (mainerAgentEntry.canisterType) {
                    case (#MainerAgent(#Own)) {
                        cyclesUsed := cyclesUsed + costGenerateResponseOwnctrl + costGenerateResponseOwnllm;
                    };
                    case (#MainerAgent(#ShareAgent)) {
                        cyclesUsed := cyclesUsed + costGenerateResponseSactrl + cyclesGenerateResponseSactrlSsctrl;
                    };
                    case (_) { return #Err(#Other("Unsupported")); }
                    };
                
                D.print("GameState: getMainerCyclesUsedPerResponse - cyclesUsed: " # debug_show(cyclesUsed) # " returned to mAiner (" # debug_show(mainerAgentEntry.canisterType) # ") " # Principal.toText(msg.caller));
                return #Ok(cyclesUsed);
            };
        };
    };
    
    // Cycle Flow Settings Admin Endpoints
    public shared (msg) func getCyclesFlowAdmin() : async Types.CyclesFlowResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        // Return the current cycles flow settings
        let cyclesFlow : Types.CyclesFlow = {
            // mAIner creation
            cyclesCreateMainerMarginGs = cyclesCreateMainerMarginGs;
            cyclesCreatemMainerMarginMc = cyclesCreatemMainerMarginMc;
            cyclesCreateMainerLlmTargetBalance = cyclesCreateMainerLlmTargetBalance;
            costCreateMainerCtrl = costCreateMainerCtrl;
            costCreateMainerLlm = costCreateMainerLlm;
            costCreateMcMainerCtrl = costCreateMcMainerCtrl;
            costCreateMcMainerLlm = costCreateMcMainerLlm;
            costUpgradeMainerCtrl = costUpgradeMainerCtrl;
            costUpgradeMainerLlm = costUpgradeMainerLlm;
            costUpgradeMcMainerCtrl = costUpgradeMcMainerCtrl;
            costUpgradeMcMainerLlm = costUpgradeMcMainerLlm;


            // Generations
            dailyChallenges = dailyChallenges;
            dailySubmissionsPerOwnLOW = dailySubmissionsPerOwnLOW;
            dailySubmissionsPerOwnMEDIUM = dailySubmissionsPerOwnMEDIUM;
            dailySubmissionsPerOwnHIGH = dailySubmissionsPerOwnHIGH;
            dailySubmissionsPerShareLOW = dailySubmissionsPerShareLOW;
            dailySubmissionsPerShareMEDIUM = dailySubmissionsPerShareMEDIUM;
            dailySubmissionsPerShareHIGH = dailySubmissionsPerShareHIGH;
            dailySubmissionsAllOwn = dailySubmissionsAllOwn;
            dailySubmissionsAllShare = dailySubmissionsAllShare;
            marginFailedSubmissionCut = marginFailedSubmissionCut;
            marginCost = marginCost;
            submissionFee = submissionFee;

            numChallengerLlms = numChallengerLlms;
            numJudgeLlms = numJudgeLlms;
            numShareServiceLlms = numShareServiceLlms;

            costIdleBurnRateGs = costIdleBurnRateGs;
            costIdleBurnRateMc = costIdleBurnRateMc;
            costIdleBurnRateChctrl = costIdleBurnRateChctrl;
            costIdleBurnRateChllm = costIdleBurnRateChllm;
            costIdleBurnRateJuctrl = costIdleBurnRateJuctrl;
            costIdleBurnRateJullm = costIdleBurnRateJullm;
            costIdleBurnRateSsctrl = costIdleBurnRateSsctrl;
            costIdleBurnRateSsllm = costIdleBurnRateSsllm;

            costIdleBurnRateSactrl = costIdleBurnRateSactrl;
            costIdleBurnRateSallm = costIdleBurnRateSallm;
            costIdleBurnRateOwnctrl = costIdleBurnRateOwnctrl;
            costIdleBurnRateOwnllm = costIdleBurnRateOwnllm;

            costGenerateChallengeGs = costGenerateChallengeGs;
            costGenerateChallengeChctrl = costGenerateChallengeChctrl;
            costGenerateChallengeChllm = costGenerateChallengeChllm;
            costGenerateScoreGs = costGenerateScoreGs;
            costGenerateScoreJuctrl = costGenerateScoreJuctrl;
            costGenerateScoreJullm = costGenerateScoreJullm;
            costGenerateResponseOwnGs = costGenerateResponseOwnGs;
            costGenerateResponseOwnctrl = costGenerateResponseOwnctrl;
            costGenerateResponseOwnllm = costGenerateResponseOwnllm;
            costGenerateResponseShareGs = costGenerateResponseShareGs;
            costGenerateResponseSactrl = costGenerateResponseSactrl;
            costGenerateResponseSsctrl = costGenerateResponseSsctrl;
            costGenerateResponseSsllm = costGenerateResponseSsllm;

            cyclesGenerateChallengeGsChctrl = cyclesGenerateChallengeGsChctrl;
            cyclesGenerateChallengeChctrlChllm = cyclesGenerateChallengeChctrlChllm;
            cyclesBurntChallengeGeneration = cyclesBurntChallengeGeneration;
            cyclesGenerateScoreGsJuctrl = cyclesGenerateScoreGsJuctrl;
            cyclesGenerateScoreJuctrlJullm = cyclesGenerateScoreJuctrlJullm;
            cyclesBurntJudgeScoring = cyclesBurntJudgeScoring;
            cyclesGenerateResponseOwnctrlGs = cyclesGenerateResponseOwnctrlGs;
            cyclesGenerateResponseOwnctrlOwnllmLOW = cyclesGenerateResponseOwnctrlOwnllmLOW;
            cyclesGenerateResponseOwnctrlOwnllmMEDIUM = cyclesGenerateResponseOwnctrlOwnllmMEDIUM;
            cyclesGenerateResponseOwnctrlOwnllmHIGH = cyclesGenerateResponseOwnctrlOwnllmHIGH;
            cyclesGenerateResponseSactrlSsctrl = cyclesGenerateResponseSactrlSsctrl;
            cyclesGenerateResponseSsctrlGs = cyclesGenerateResponseSsctrlGs;
            cyclesGenerateResponseSsctrlSsllm = cyclesGenerateResponseSsctrlSsllm;
            cyclesBurntResponseGenerationOwn = cyclesBurntResponseGenerationOwn;
            cyclesBurntResponseGenerationShare = cyclesBurntResponseGenerationShare;
            cyclesSubmitResponse = cyclesSubmitResponse;
            protocolOperationFeesCut = protocolOperationFeesCut;
            cyclesFailedSubmissionCut = cyclesFailedSubmissionCut;
        };

        return #Ok(cyclesFlow);
    };

    public shared (msg) func resetCyclesFlowAdmin() : async Types.StatusCodeRecordResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        resetCyclesFlow();

        return #Ok({ status_code = 200 });
    };

    public shared (msg) func setCyclesFlowAdmin(settings: Types.CyclesFlowSettings) : async Types.StatusCodeRecordResult {
        // Function to allow the admin to set the parameters and the calculated values in stable memory
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        // Optionally, update the Protocol parameters
        switch (settings.dailyChallenges) { case (null) {}; case (?value) { dailyChallenges := value; }; }; // TODO: remove this once we update it automatically
        switch (settings.dailySubmissionsPerOwnLOW) { case (null) {}; case (?value) { dailySubmissionsPerOwnLOW := value; }; };
        switch (settings.dailySubmissionsPerOwnMEDIUM) { case (null) {}; case (?value) { dailySubmissionsPerOwnMEDIUM := value; }; };
        switch (settings.dailySubmissionsPerOwnHIGH) { case (null) {}; case (?value) { dailySubmissionsPerOwnHIGH := value; }; };
        switch (settings.dailySubmissionsPerShareLOW) { case (null) {}; case (?value) { dailySubmissionsPerShareLOW := value; }; };
        switch (settings.dailySubmissionsPerShareMEDIUM) { case (null) {}; case (?value) { dailySubmissionsPerShareMEDIUM := value; }; };
        switch (settings.dailySubmissionsPerShareHIGH) { case (null) {}; case (?value) { dailySubmissionsPerShareHIGH := value; }; };
        switch (settings.dailySubmissionsAllOwn) { case (null) {}; case (?value) { dailySubmissionsAllOwn := value; }; }; // TODO: remove this once we update it automatically
        switch (settings.dailySubmissionsAllShare) { case (null) {}; case (?value) { dailySubmissionsAllShare := value; }; }; // TODO: remove this once we update it automatically
        switch (settings.marginFailedSubmissionCut) { case (null) {}; case (?value) { marginFailedSubmissionCut := value; }; };
        switch (settings.marginCost) { case (null) {}; case (?value) { marginCost := value; }; };
        switch (settings.submissionFee) { case (null) {}; case (?value) { submissionFee := value; }; };
        switch (settings.protocolOperationFeesCut) { case (null) {}; case (?value) { protocolOperationFeesCut := value; }; };

        // Optionally, update the mAIner creation parameters
        switch (settings.cyclesCreateMainerMarginGs) { case (null) {}; case (?value) { cyclesCreateMainerMarginGs := value; }; };
        switch (settings.cyclesCreatemMainerMarginMc) { case (null) {}; case (?value) { cyclesCreatemMainerMarginMc := value; }; };
        switch (settings.cyclesCreateMainerLlmTargetBalance) { case (null) {}; case (?value) { cyclesCreateMainerLlmTargetBalance := value; }; };
        switch (settings.costCreateMainerCtrl) { case (null) {}; case (?value) { costCreateMainerCtrl := value; }; };
        switch (settings.costCreateMainerLlm) { case (null) {}; case (?value) { costCreateMainerLlm := value; }; };
        switch (settings.costCreateMcMainerCtrl) { case (null) {}; case (?value) { costCreateMcMainerCtrl := value; }; };
        switch (settings.costCreateMcMainerLlm) { case (null) {}; case (?value) { costCreateMcMainerLlm := value; }; };
        
        // Optionally, update the mAIner upgrade parameters
        switch (settings.costUpgradeMainerCtrl) { case (null) {}; case (?value) { costUpgradeMainerCtrl := value; }; };
        switch (settings.costUpgradeMainerLlm) { case (null) {}; case (?value) { costUpgradeMainerLlm := value; }; };
        switch (settings.costUpgradeMcMainerCtrl) { case (null) {}; case (?value) { costUpgradeMcMainerCtrl := value; }; };
        switch (settings.costUpgradeMcMainerLlm) { case (null) {}; case (?value) { costUpgradeMcMainerLlm := value; }; };
            
        // Optionally, update the number of LLMs
        // TODO: remove this once we update it automatically as part of the protocol
        switch (settings.numChallengerLlms) { case (null) {}; case (?value) { numChallengerLlms := value; }; };
        switch (settings.numJudgeLlms) { case (null) {}; case (?value) { numJudgeLlms := value; }; };
        switch (settings.numShareServiceLlms) { case (null) {}; case (?value) { numShareServiceLlms := value; }; };

        // Optionally, update the idle burn rates for protocol canisters
        switch (settings.costIdleBurnRateGs) { case (null) {}; case (?value) { costIdleBurnRateGs := value; }; };
        switch (settings.costIdleBurnRateMc) { case (null) {}; case (?value) { costIdleBurnRateMc := value; }; };
        switch (settings.costIdleBurnRateChctrl) { case (null) {}; case (?value) { costIdleBurnRateChctrl := value; }; };
        switch (settings.costIdleBurnRateChllm) { case (null) {}; case (?value) { costIdleBurnRateChllm := value; }; };
        switch (settings.costIdleBurnRateJuctrl) { case (null) {}; case (?value) { costIdleBurnRateJuctrl := value; }; };
        switch (settings.costIdleBurnRateJullm) { case (null) {}; case (?value) { costIdleBurnRateJullm := value; }; };
        switch (settings.costIdleBurnRateSsctrl) { case (null) {}; case (?value) { costIdleBurnRateSsctrl := value; }; };
        switch (settings.costIdleBurnRateSsllm) { case (null) {}; case (?value) { costIdleBurnRateSsllm := value; }; };

        // Optionally, update the idle burn rates for user canisters
        switch (settings.costIdleBurnRateSactrl) { case (null) {}; case (?value) { costIdleBurnRateSactrl := value; }; };
        switch (settings.costIdleBurnRateSallm) { case (null) {}; case (?value) { costIdleBurnRateSallm := value; }; };
        switch (settings.costIdleBurnRateOwnctrl) { case (null) {}; case (?value) { costIdleBurnRateOwnctrl := value; }; };
        switch (settings.costIdleBurnRateOwnllm) { case (null) {}; case (?value) { costIdleBurnRateOwnllm := value; }; };
        
        // Optionally, update Generation cost
        switch (settings.costGenerateChallengeGs) { case (null) {}; case (?value) { costGenerateChallengeGs := value; }; };
        switch (settings.costGenerateChallengeChctrl) { case (null) {}; case (?value) { costGenerateChallengeChctrl := value; }; };
        switch (settings.costGenerateChallengeChllm) { case (null) {}; case (?value) { costGenerateChallengeChllm := value; }; };
        
        switch (settings.costGenerateScoreGs) { case (null) {}; case (?value) { costGenerateScoreGs := value; }; };
        switch (settings.costGenerateScoreJuctrl) { case (null) {}; case (?value) { costGenerateScoreJuctrl := value; }; };
        switch (settings.costGenerateScoreJullm) { case (null) {}; case (?value) { costGenerateScoreJullm := value; }; };

        switch (settings.costGenerateResponseOwnGs) { case (null) {}; case (?value) { costGenerateResponseOwnGs := value; }; };
        switch (settings.costGenerateResponseOwnctrl) { case (null) {}; case (?value) { costGenerateResponseOwnctrl := value; }; };
        switch (settings.costGenerateResponseOwnllm) { case (null) {}; case (?value) { costGenerateResponseOwnllm := value; }; };
        
        switch (settings.costGenerateResponseShareGs) { case (null) {}; case (?value) { costGenerateResponseShareGs := value; }; };
        switch (settings.costGenerateResponseSactrl) { case (null) {}; case (?value) { costGenerateResponseSactrl := value; }; };
        switch (settings.costGenerateResponseSsctrl) { case (null) {}; case (?value) { costGenerateResponseSsctrl := value; }; };
        switch (settings.costGenerateResponseSsllm) { case (null) {}; case (?value) { costGenerateResponseSsllm := value; }; };

        // Then calculate & set the cycles flow values
        setCyclesFlow();

        // Optionally, update calculated cycles flow values (these are computed, but can be overridden)
        switch (settings.cyclesGenerateChallengeGsChctrl) { case (null) {}; case (?value) { cyclesGenerateChallengeGsChctrl := value; }; };
        switch (settings.cyclesGenerateChallengeChctrlChllm) { case (null) {}; case (?value) { cyclesGenerateChallengeChctrlChllm := value; }; };
        switch (settings.cyclesBurntChallengeGeneration) { case (null) {}; case (?value) { cyclesBurntChallengeGeneration := value; }; };
        switch (settings.cyclesGenerateScoreGsJuctrl) { case (null) {}; case (?value) { cyclesGenerateScoreGsJuctrl := value; }; };
        switch (settings.cyclesGenerateScoreJuctrlJullm) { case (null) {}; case (?value) { cyclesGenerateScoreJuctrlJullm := value; }; };
        switch (settings.cyclesBurntJudgeScoring) { case (null) {}; case (?value) { cyclesBurntJudgeScoring := value; }; };
        switch (settings.cyclesGenerateResponseOwnctrlGs) { case (null) {}; case (?value) { cyclesGenerateResponseOwnctrlGs := value; }; };
        switch (settings.cyclesGenerateResponseOwnctrlOwnllmLOW) { case (null) {}; case (?value) { cyclesGenerateResponseOwnctrlOwnllmLOW := value; }; };
        switch (settings.cyclesGenerateResponseOwnctrlOwnllmMEDIUM) { case (null) {}; case (?value) { cyclesGenerateResponseOwnctrlOwnllmMEDIUM := value; }; };
        switch (settings.cyclesGenerateResponseOwnctrlOwnllmHIGH) { case (null) {}; case (?value) { cyclesGenerateResponseOwnctrlOwnllmHIGH := value; }; };
        switch (settings.cyclesGenerateResponseSactrlSsctrl) { case (null) {}; case (?value) { cyclesGenerateResponseSactrlSsctrl := value; }; };
        switch (settings.cyclesGenerateResponseSsctrlGs) { case (null) {}; case (?value) { cyclesGenerateResponseSsctrlGs := value; }; };
        switch (settings.cyclesGenerateResponseSsctrlSsllm) { case (null) {}; case (?value) { cyclesGenerateResponseSsctrlSsllm := value; }; };
        switch (settings.cyclesBurntResponseGenerationOwn) { case (null) {}; case (?value) { cyclesBurntResponseGenerationOwn := value; }; };
        switch (settings.cyclesBurntResponseGenerationShare) { case (null) {}; case (?value) { cyclesBurntResponseGenerationShare := value; }; };
        switch (settings.cyclesSubmitResponse) { case (null) {}; case (?value) { cyclesSubmitResponse := value; }; };
        switch (settings.cyclesFailedSubmissionCut) { case (null) {}; case (?value) { cyclesFailedSubmissionCut := value; }; };

        return #Ok({ status_code = 200 });
    };

    // The total daily idle burn rate of all the canisters
    private func getDailyIdleBurnRate() : Nat {
        let numOwnMainers : Nat = 0;   // TODO: use the actual value
        let numShareMainers : Nat = 0; // TODO: use the actual value
        let dailyIdleBurnRate : Nat = 
                costIdleBurnRateGs + costIdleBurnRateMc + 
                costIdleBurnRateChctrl + numChallengerLlms   * costIdleBurnRateChllm + 
                costIdleBurnRateJuctrl + numJudgeLlms        * costIdleBurnRateJullm + 
                costIdleBurnRateSsctrl + numShareServiceLlms * costIdleBurnRateSsllm +
                numShareMainers *  costIdleBurnRateSactrl +
                numOwnMainers   * (costIdleBurnRateOwnctrl + costIdleBurnRateOwnllm); // TODO: update once we allow an Own mAIner to have multiple LLMs
        D.print("GameState: setDailyIdleBurnRate - dailyIdleBurnRate    : " # debug_show(dailyIdleBurnRate));
        return dailyIdleBurnRate;
    };

    //-------------------------------------------------------------------------
    // Admin RBAC Storage
    //-------------------------------------------------------------------------
    var adminRoleAssignmentsStable : [(Text, Types.AdminRoleAssignment)] = [];
    transient var adminRoleAssignmentsStorage : HashMap.HashMap<Text, Types.AdminRoleAssignment> = HashMap.HashMap(0, Text.equal, Text.hash);

    private func putAdminRole(principal : Text, assignment : Types.AdminRoleAssignment) : Bool {
        adminRoleAssignmentsStorage.put(principal, assignment);
        return true;
    };

    private func getAdminRole(principal : Text) : ?Types.AdminRoleAssignment {
        switch (adminRoleAssignmentsStorage.get(principal)) {
            case (null) { return null; };
            case (?assignment) { return ?assignment; };
        };
    };

    private func removeAdminRole(principal : Text) : Bool {
        switch (adminRoleAssignmentsStorage.get(principal)) {
            case (null) { return false; };
            case (?assignment) {
                let removeResult = adminRoleAssignmentsStorage.remove(principal);
                return true;
            };
        };
    };

    private func getAllAdminRoles() : [Types.AdminRoleAssignment] {
        let assignments : Iter.Iter<Types.AdminRoleAssignment> = adminRoleAssignmentsStorage.vals();
        return Iter.toArray(assignments);
    };

    // Helper function to check admin permissions
    private func hasAdminRole(principal : Principal, requiredRole : Types.AdminRole) : Bool {
        // Controllers automatically have all permissions
        if (Principal.isController(principal)) {
            return true;
        };

        // Check for assigned role
        let principalText = Principal.toText(principal);
        switch (getAdminRole(principalText)) {
            case (null) { return false; };
            case (?assignment) {
                switch (assignment.role, requiredRole) {
                    // AdminUpdate includes AdminQuery
                    case (#AdminUpdate, #AdminQuery) { true };
                    case (#AdminUpdate, #AdminUpdate) { true };
                    // AdminQuery only has query permissions
                    case (#AdminQuery, #AdminQuery) { true };
                    // All other combinations fail
                    case _ { false };
                };
            };
        };
    };

    // Add an admin role assignment (controller-only)
    public shared(msg) func assignAdminRole(input : Types.AssignAdminRoleInputRecord) : async Types.AdminRoleAssignmentResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        let assignment : Types.AdminRoleAssignment = {
            principal = input.principal;
            role = input.role;
            assignedBy = Principal.toText(msg.caller);
            assignedAt = Nat64.fromNat(Int.abs(Time.now()));
            note = input.note;
        };

        // Store the assignment (replaces any existing assignment for this principal)
        let _ = putAdminRole(input.principal, assignment);

        #Ok(assignment)
    };

    // Remove an admin role assignment (controller-only)
    public shared(msg) func revokeAdminRole(principal: Text) : async Types.TextResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        let removed = removeAdminRole(principal);
        if (removed) {
            #Ok("Admin role revoked for principal: " # principal)
        } else {
            #Err(#Other("No admin role found for principal: " # principal))
        }
    };

    // Get all admin role assignments (controller-only)
    public shared query(msg) func getAdminRoles() : async Types.AdminRoleAssignmentsResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        #Ok(getAllAdminRoles())
    };

    //-------------------------------------------------------------------------

    // Official Challenger canisters
    var challengerCanistersStorageStable : [(Text, Types.OfficialProtocolCanister)] = [];
    transient var challengerCanistersStorage : HashMap.HashMap<Text, Types.OfficialProtocolCanister> = HashMap.HashMap(0, Text.equal, Text.hash);
    
    private func putChallengerCanister(canisterAddress : Text, canisterEntry : Types.OfficialProtocolCanister) : Bool {
        challengerCanistersStorage.put(canisterAddress, canisterEntry);
        return true;
    };

    private func getChallengerCanister(canisterAddress : Text) : ?Types.OfficialProtocolCanister {
        switch (challengerCanistersStorage.get(canisterAddress)) {
            case (null) { return null; };
            case (?canisterEntry) { return ?canisterEntry; };
        };
    };

    private func removeChallengerCanister(canisterAddress : Text) : Bool {
        switch (challengerCanistersStorage.get(canisterAddress)) {
            case (null) { return false; };
            case (?canisterEntry) {
                let removeResult = challengerCanistersStorage.remove(canisterAddress);
                return true;
            };
        };
    };

    // Official Judge canisters
    var judgeCanistersStorageStable : [(Text, Types.OfficialProtocolCanister)] = [];
    transient var judgeCanistersStorage : HashMap.HashMap<Text, Types.OfficialProtocolCanister> = HashMap.HashMap(0, Text.equal, Text.hash);
    
    private func putJudgeCanister(canisterAddress : Text, canisterEntry : Types.OfficialProtocolCanister) : Bool {
        judgeCanistersStorage.put(canisterAddress, canisterEntry);
        return true;
    };

    private func getJudgeCanister(canisterAddress : Text) : ?Types.OfficialProtocolCanister {
        switch (judgeCanistersStorage.get(canisterAddress)) {
            case (null) { return null; };
            case (?canisterEntry) { return ?canisterEntry; };
        };
    };

    private func removeJudgeCanister(canisterAddress : Text) : Bool {
        switch (judgeCanistersStorage.get(canisterAddress)) {
            case (null) { return false; };
            case (?canisterEntry) {
                let removeResult = judgeCanistersStorage.remove(canisterAddress);
                return true;
            };
        };
    };

    private func getRandomJudgeCanister() : ?Types.OfficialProtocolCanister {
        // For now, this function isn't random but always returns the first entry
        let canisterIds : Iter.Iter<Types.OfficialProtocolCanister> = judgeCanistersStorage.vals();
        switch (canisterIds.next()) {
            case (null) { return null; };
            case (?canisterEntry) { return ?canisterEntry; };
        };
    };

    // Official mAIner Creator canisters
    var mainerCreatorCanistersStorageStable : [(Text, Types.OfficialProtocolCanister)] = [];
    transient var mainerCreatorCanistersStorage : HashMap.HashMap<Text, Types.OfficialProtocolCanister> = HashMap.HashMap(0, Text.equal, Text.hash);
    
    private func putMainerCreatorCanister(canisterAddress : Text, canisterEntry : Types.OfficialProtocolCanister) : Bool {
        mainerCreatorCanistersStorage.put(canisterAddress, canisterEntry);
        return true;
    };

    private func getMainerCreatorCanister(canisterAddress : Text) : ?Types.OfficialProtocolCanister {
        D.print("GameState: getMainerCreatorCanister - canisterAddress: " # debug_show(canisterAddress));
        let mainerCreatorCanistersEntries = Iter.toArray(mainerCreatorCanistersStorage.entries());
        D.print("GameState: getMainerCreatorCanister - mainerCreatorCanistersStorage: " # debug_show(mainerCreatorCanistersEntries));
        switch (mainerCreatorCanistersStorage.get(canisterAddress)) {
            case (null) { return null; };
            case (?canisterEntry) { return ?canisterEntry; };
        };
    };

    private func removeMainerCreatorCanister(canisterAddress : Text) : Bool {
        switch (mainerCreatorCanistersStorage.get(canisterAddress)) {
            case (null) { return false; };
            case (?canisterEntry) {
                let removeResult = mainerCreatorCanistersStorage.remove(canisterAddress);
                return true;
            };
        };
    };

    private func getNextMainerCreatorCanisterEntry() : ?Types.OfficialProtocolCanister {
        // Note: if this should be used for load balancing, then a different implementation is needed (likely by keeping an index of last used canister)
        return mainerCreatorCanistersStorage.vals().next();
    };

    // Official Shared mAIning Service canisters
    var sharedServiceCanistersStorageStable : [(Text, Types.OfficialProtocolCanister)] = [];
    transient var sharedServiceCanistersStorage : HashMap.HashMap<Text, Types.OfficialProtocolCanister> = HashMap.HashMap(0, Text.equal, Text.hash);
    
    private func putSharedServiceCanister(canisterAddress : Text, canisterEntry : Types.OfficialProtocolCanister) : Bool {
        sharedServiceCanistersStorage.put(canisterAddress, canisterEntry);
        return true;
    };

    private func getSharedServiceCanister(canisterAddress : Text) : ?Types.OfficialProtocolCanister {
        D.print("GameState: getSharedServiceCanister - canisterAddress: " # debug_show(canisterAddress));
        let canistersEntries = Iter.toArray(sharedServiceCanistersStorage.entries());
        D.print("GameState: getSharedServiceCanister - canistersEntries: " # debug_show(canistersEntries));
        switch (sharedServiceCanistersStorage.get(canisterAddress)) {
            case (null) { return null; };
            case (?canisterEntry) { return ?canisterEntry; };
        };
    };

    private func removeSharedServiceCanister(canisterAddress : Text) : Bool {
        switch (sharedServiceCanistersStorage.get(canisterAddress)) {
            case (null) { return false; };
            case (?canisterEntry) {
                let removeResult = sharedServiceCanistersStorage.remove(canisterAddress);
                return true;
            };
        };
    };

    private func getNextSharedServiceCanisterEntry() : ?Types.OfficialProtocolCanister {
        // Note: If this should be used for load balancing, then a different implementation is needed (likely by keeping an index of last used canister)
        return sharedServiceCanistersStorage.vals().next();
    };

    // mAIner Registry: Official mAIner agent canisters (owned by users)
    var mainerAgentCanistersStorageStable : [(Text, Types.OfficialMainerAgentCanister)] = [];
    transient var mainerAgentCanistersStorage : HashMap.HashMap<Text, Types.OfficialMainerAgentCanister> = HashMap.HashMap(0, Text.equal, Text.hash);
    var mainerAgentCanistersStorageBackup : [(Text, Types.OfficialMainerAgentCanister)] = [];
    
    var userToMainerAgentsStorageStable : [(Principal, List.List<Types.OfficialMainerAgentCanister>)] = [];
    transient var userToMainerAgentsStorage : HashMap.HashMap<Principal, List.List<Types.OfficialMainerAgentCanister>> = HashMap.HashMap(0, Principal.equal, Principal.hash);
    var userToMainerAgentsStorageBackup : [(Principal, List.List<Types.OfficialMainerAgentCanister>)] = [];

    private func putMainerAgentCanister(canisterAddress : Text, canisterEntry : Types.OfficialMainerAgentCanister) : Types.MainerAgentCanisterResult {
        mainerAgentCanistersStorage.put(canisterAddress, canisterEntry);
        return #Ok(canisterEntry);
    };

    private func getMainerAgentCanister(canisterAddress : Text) : ?Types.OfficialMainerAgentCanister {
        switch (mainerAgentCanistersStorage.get(canisterAddress)) {
            case (null) { return null; };
            case (?canisterEntry) { return ?canisterEntry; };
        };
    };

    private func removeMainerAgentCanister(canisterAddress : Text) : Bool {
        switch (mainerAgentCanistersStorage.get(canisterAddress)) {
            case (null) { return false; };
            case (?canisterEntry) {
                let removeResult = mainerAgentCanistersStorage.remove(canisterAddress);
                // TODO: remove from userToMainerAgentsStorage
                return true;
            };
        };
    };

    private func putUserMainerAgent(canisterEntry : Types.OfficialMainerAgentCanister) : Bool {
        switch (getUserMainerAgents(canisterEntry.ownedBy)) {
            case (null) {
                // first entry
                let userCanistersList : List.List<Types.OfficialMainerAgentCanister> = List.make<Types.OfficialMainerAgentCanister>(canisterEntry);
                userToMainerAgentsStorage.put(canisterEntry.ownedBy, userCanistersList);
                return true;
            };
            case (?userCanistersList) { 
                //existing list, add entry to it
                // Deduplicate (based on address or creationTimestamp)
                let filteredUserCanistersList : List.List<Types.OfficialMainerAgentCanister> = List.filter(userCanistersList, func(listEntry: Types.OfficialMainerAgentCanister) : Bool {
                    if (canisterEntry.address == "" or listEntry.address == "") {
                        // Use creationTimestamp when either address is empty
                        listEntry.creationTimestamp != canisterEntry.creationTimestamp
                    } else {
                        // Use address when both have addresses
                        listEntry.address != canisterEntry.address
                    }
                });
                let updatedUserCanistersList : List.List<Types.OfficialMainerAgentCanister> = List.push<Types.OfficialMainerAgentCanister>(canisterEntry, filteredUserCanistersList);
                userToMainerAgentsStorage.put(canisterEntry.ownedBy, updatedUserCanistersList);
                return true;
            }; 
        };
    };

    private func getUserMainerAgents(userId : Principal) : ?List.List<Types.OfficialMainerAgentCanister> {
        switch (userToMainerAgentsStorage.get(userId)) {
            case (null) { return null; };
            case (?userCanistersList) { return ?userCanistersList; };
        };
    };

    // Admin function to check user-mAIner mapping consistency
    // Returns info about any discrepancies between the two storage structures
    public shared query (msg) func checkUserMainerMappingConsistencyAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        // Count total mAIners in main storage
        var totalMainersInStorage : Nat = 0;
        for ((address, mainerEntry) in mainerAgentCanistersStorage.entries()) {
            totalMainersInStorage += 1;
        };

        // Count total mAIners in user mapping
        var totalMainersInUserMapping : Nat = 0;
        for ((user, mainersList) in userToMainerAgentsStorage.entries()) {
            totalMainersInUserMapping += List.size(mainersList);
        };

        // Count unique users in user mapping
        var uniqueUsers : Nat = 0;
        for ((user, mainersList) in userToMainerAgentsStorage.entries()) {
            uniqueUsers += 1;
        };

        let statusMsg = "Total mAIners in storage: " # Nat.toText(totalMainersInStorage) 
                      # ", Total mAIners in user mapping: " # Nat.toText(totalMainersInUserMapping)
                      # ", Unique users: " # Nat.toText(uniqueUsers);

        if (totalMainersInStorage != totalMainersInUserMapping) {
            let authRecord = { auth = "INCONSISTENCY: " # statusMsg # " - Run rebuildUserMainerMappingAdmin() to fix." };
            return #Ok(authRecord);
        } else {
            let authRecord = { auth = "OK: Mapping is consistent. " # statusMsg };
            return #Ok(authRecord);
        };
    };

    // Admin function to rebuild userToMainerAgentsStorage from mainerAgentCanistersStorage
    // This is useful if the user-to-mAIner mapping gets corrupted during an upgrade (it rebuilds the entire mapping)
    // Run only if absolutely necessary for emergency recovery
    public shared (msg) func rebuildUserMainerMappingAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        // Backup existing mapping
        mainerAgentCanistersStorageBackup := Iter.toArray(mainerAgentCanistersStorage.entries());
        userToMainerAgentsStorageBackup := Iter.toArray(userToMainerAgentsStorage.entries());

        // Build a new temporary mapping
        var newUserToMainerAgentsStorage : HashMap.HashMap<Principal, List.List<Types.OfficialMainerAgentCanister>> = HashMap.HashMap(0, Principal.equal, Principal.hash);
        
        // Rebuild from mainerAgentCanistersStorage
        var rebuiltCount : Nat = 0;
        for ((address, mainerEntry) in mainerAgentCanistersStorage.entries()) {
            // Add this mAIner to the user's list
            switch (newUserToMainerAgentsStorage.get(mainerEntry.ownedBy)) {
                case (null) {
                    // First mAIner for this user
                    let userCanistersList : List.List<Types.OfficialMainerAgentCanister> = List.make<Types.OfficialMainerAgentCanister>(mainerEntry);
                    newUserToMainerAgentsStorage.put(mainerEntry.ownedBy, userCanistersList);
                    rebuiltCount += 1;
                };
                case (?userCanistersList) {
                    // Add to existing list, with deduplication based on address
                    let filteredUserCanistersList : List.List<Types.OfficialMainerAgentCanister> = List.filter(userCanistersList, func(listEntry: Types.OfficialMainerAgentCanister) : Bool { listEntry.address != mainerEntry.address });
                    let updatedUserCanistersList : List.List<Types.OfficialMainerAgentCanister> = List.push<Types.OfficialMainerAgentCanister>(mainerEntry, filteredUserCanistersList);
                    newUserToMainerAgentsStorage.put(mainerEntry.ownedBy, updatedUserCanistersList);
                    rebuiltCount += 1;
                };
            };
        };

        // Replace the old mapping with the new one
        userToMainerAgentsStorage := newUserToMainerAgentsStorage;

        let authRecord = { auth = "Rebuilt user-mAIner mapping for " # Nat.toText(rebuiltCount) # " mAIners" };
        return #Ok(authRecord);
    };

    // Caution: function that returns all mAIner agents
    private func getMainerAgents() : [Types.OfficialMainerAgentCanister] {
        var mainerAgents : List.List<Types.OfficialMainerAgentCanister> = List.nil<Types.OfficialMainerAgentCanister>();
        for (userMainerAgentsList in userToMainerAgentsStorage.vals()) {
            mainerAgents := List.append<Types.OfficialMainerAgentCanister>(userMainerAgentsList, mainerAgents);    
        };
        return List.toArray(mainerAgents);
    };

    private func getNumberMainerAgents(mainerType : Types.MainerAgentCanisterType) : Nat {
        switch (mainerType) {
            case (#Own) {
                let iter = mainerAgentCanistersStorage.vals();
                let mappedIter = Iter.filter(iter, func (mainerEntry : Types.OfficialMainerAgentCanister) : Bool {
                    switch (mainerEntry.mainerConfig.mainerAgentCanisterType) {
                        case (#Own) { return true; };
                        case (#ShareAgent) { return false; };
                        case (_) { return false; }
                    };
                });
                return Iter.size(mappedIter);
            };
            case (#ShareAgent) {
                let iter = mainerAgentCanistersStorage.vals();
                let mappedIter = Iter.filter(iter, func (mainerEntry : Types.OfficialMainerAgentCanister) : Bool {
                    switch (mainerEntry.mainerConfig.mainerAgentCanisterType) {
                        case (#Own) { return false; };
                        case (#ShareAgent) { return true; };
                        case (_) { return false; }
                    };
                });
                return Iter.size(mappedIter);                
            };
            case (_) { return 0; }
        };
    };

    private func removeUserMainerAgent(canisterEntry : Types.OfficialMainerAgentCanister) : Bool {
        switch (getUserMainerAgents(canisterEntry.ownedBy)) {
            case (null) { return false; };
            case (?userCanistersList) { 
                //existing list, remove entry from it
                let updatedUserCanistersList : List.List<Types.OfficialMainerAgentCanister> = List.filter(userCanistersList, func(listEntry: Types.OfficialProtocolCanister) : Bool { listEntry.address != canisterEntry.address });
                userToMainerAgentsStorage.put(canisterEntry.ownedBy, updatedUserCanistersList);
                return true;
            }; 
        };
    };

    private func isNotUnlockedMainerEntry(canister : Types.OfficialMainerAgentCanister) : Bool {
        canister.status != #Unlocked or canister.address != ""
    };
        
    public shared (msg) func cleanUnlockedMainerStoragesAdmin() : async Types.AuthRecordResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        let sizeMainerAgentCanistersStorage : Nat = mainerAgentCanistersStorage.size();

        // Clean mainerAgentCanistersStorage
        mainerAgentCanistersStorage := HashMap.mapFilter<Text, Types.OfficialMainerAgentCanister, Types.OfficialMainerAgentCanister>(
            mainerAgentCanistersStorage,
            Text.equal,
            Text.hash,
            func (_k, v) {
                if (isNotUnlockedMainerEntry(v)) { ?v } else { null }
            }
        );

        // Clean userToMainerAgentsStorage
        userToMainerAgentsStorage := HashMap.mapFilter<Principal, List.List<Types.OfficialMainerAgentCanister>, List.List<Types.OfficialMainerAgentCanister>>(
            userToMainerAgentsStorage,
            Principal.equal,
            Principal.hash,
            func (_k, v) {
                let filteredList = List.filter<Types.OfficialMainerAgentCanister>(
                    v,
                    isNotUnlockedMainerEntry
                );
                if (List.size(filteredList) > 0) { ?filteredList } else { null }
            }
        );

        let removedItemsMainerAgentCanistersStorage = sizeMainerAgentCanistersStorage - mainerAgentCanistersStorage.size();

        let authRecord = { auth = "You removed the following number of items from mainerAgentCanistersStorage: " # debug_show(removedItemsMainerAgentCanistersStorage) };
        return #Ok(authRecord);
    };

    // Open topics for Challenges to be generated
    var openChallengeTopicsStorageStable : [(Text, Types.ChallengeTopic)] = [];
    transient var openChallengeTopicsStorage : HashMap.HashMap<Text, Types.ChallengeTopic> = HashMap.HashMap(0, Text.equal, Text.hash);
    
    // Round-robin counter for challenge topic selection
    var roundRobinTopicIndex : Nat = 0;

    // Round-robin counter for challenge selection
    var roundRobinChallengeIndex : Nat = 0;

    private func putOpenChallengeTopic(challengeTopicId : Text, challengeTopicEntry : Types.ChallengeTopic) : Bool {
        openChallengeTopicsStorage.put(challengeTopicId, challengeTopicEntry);
        return true;
    };

    private func getOpenChallengeTopic(challengeTopicId : Text) : ?Types.ChallengeTopic {
        switch (openChallengeTopicsStorage.get(challengeTopicId)) {
            case (null) { return null; };
            case (?challengeTopicEntry) { return ?challengeTopicEntry; };
        };
    };

    private func getOpenChallengeTopics() : [Types.ChallengeTopic] {
        return Iter.toArray(openChallengeTopicsStorage.vals());
    };

    // Admin functions for round-robin topic selection
    public shared query (msg) func getRoundRobinTopicIndexAdmin() : async Types.NatResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(roundRobinTopicIndex);
    };

    public shared (msg) func resetRoundRobinTopicIndexAdmin() : async Types.StatusCodeRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        roundRobinTopicIndex := 0;
        return #Ok({ status_code = 200 });
    };

    // Admin functions for round-robin challenge selection
    public shared query (msg) func getRoundRobinChallengeIndexAdmin() : async Types.NatResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(roundRobinChallengeIndex);
    };

    public shared (msg) func resetRoundRobinChallengeIndexAdmin() : async Types.StatusCodeRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        roundRobinChallengeIndex := 0;
        return #Ok({ status_code = 200 });
    };

    // Open challenges
    var openChallengesStorageStable : [(Text, Types.Challenge)] = [];
    transient var openChallengesStorage : HashMap.HashMap<Text, Types.Challenge> = HashMap.HashMap(0, Text.equal, Text.hash);

    private func putOpenChallenge(challengeId : Text, challengeEntry : Types.Challenge) : Bool {
        openChallengesStorage.put(challengeId, challengeEntry);
        return true;
    };

    private func getOpenChallenge(challengeId : Text) : ?Types.Challenge {
        switch (openChallengesStorage.get(challengeId)) {
            case (null) { return null; };
            case (?challengeEntry) { return ?challengeEntry; };
        };
    };

    private func getOpenChallenges() : [Types.Challenge] {
        return Iter.toArray(openChallengesStorage.vals());
    };

    private func resetOpenChallenges() : Bool {
        // Create a new empty HashMap to replace the current one
        let emptyStorage : HashMap.HashMap<Text, Types.Challenge> = HashMap.HashMap(0, Text.equal, Text.hash);
        
        // Replace the openChallengesStorage with an empty HashMap
        openChallengesStorage := emptyStorage;
        
        // Return success
        return true;
    };

    private func removeOpenChallenge(challengeId : Text) : Bool {
        switch (openChallengesStorage.get(challengeId)) {
            case (null) { return false; };
            case (?challengeEntry) {
                let removeResult = openChallengesStorage.remove(challengeId);
                return true;
            };
        };
    };

    private func closeChallenge(challengeId : Text) : Bool {
        switch (openChallengesStorage.get(challengeId)) {
            case (null) { return false; };
            case (?challengeEntry) {
                switch (putClosedChallenge(challengeEntry)) {
                    case (false) { return false; };
                    case (true) {
                        let removeResult = removeOpenChallenge(challengeId);
                        ignore removePromptCachesForChallenge(challengeEntry);
                        return removeResult;
                    };
                };
            };
        };
    };

    // Recently closed challenges
    var closedChallenges : List.List<Types.Challenge> = List.nil<Types.Challenge>();

    private func putClosedChallenge(challengeEntry : Types.Challenge) : Bool {
        closedChallenges := List.push<Types.Challenge>(challengeEntry, closedChallenges);
        let maintenanceResult = archiveClosedChallenges();
        return true;
    };

    private func getClosedChallenge(challengeId : Text) : ?Types.Challenge {
        return List.find<Types.Challenge>(closedChallenges, func(challengeEntry: Types.Challenge) : Bool { challengeEntry.challengeId == challengeId } ); 
    };

    private func getClosedChallenges() : [Types.Challenge] {
        return List.toArray<Types.Challenge>(closedChallenges);
    };

    private func removeClosedChallenge(challengeId : Text) : Bool {
        closedChallenges := List.filter(closedChallenges, func(challengeEntry: Types.Challenge) : Bool { challengeEntry.challengeId != challengeId });
        return true;
    };

    private func setClosedChallenges(newClosedChallenges : List.List<Types.Challenge>) : Bool {
        closedChallenges := newClosedChallenges;
        return true;
    };

    // Admin functions to get all closed challenges and their count
    public shared query (msg) func getClosedChallengesAdmin() : async Types.ChallengesResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        let closedChallengesArray : [Types.Challenge] = getClosedChallenges();

        return #Ok(closedChallengesArray);
    };

    public shared query (msg) func getNumClosedChallengesAdmin() : async Types.NatResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        let closedChallengesArray : [Types.Challenge] = getClosedChallenges();

        return #Ok(closedChallengesArray.size());
    };


    private func archiveClosedChallenges() : Bool {
        let numberOfClosedChallenges = List.size<Types.Challenge>(closedChallenges);
        if (numberOfClosedChallenges >= THRESHOLD_ARCHIVE_CLOSED_CHALLENGES) {
            let numberOfChallengesToArchive : Nat = THRESHOLD_ARCHIVE_CLOSED_CHALLENGES / 10;
            let indexToSplit : Nat = THRESHOLD_ARCHIVE_CLOSED_CHALLENGES - numberOfChallengesToArchive;
            let (newClosedChallenges, challengesToArchive) = List.split<Types.Challenge>(indexToSplit, closedChallenges);
            // Archive challenges
            switch (addArchivedChallenges(challengesToArchive)) {
                case (false) {
                    return false;
                };
                case (true) {
                    // then update closed challenges with remaining ones
                    switch (setClosedChallenges(newClosedChallenges)) {
                        case (true) { return true; };
                        case (false) {
                            // set again
                            closedChallenges := newClosedChallenges;
                            return true;
                        };
                    };
                };
            };
        };
        return true;
    };

    // Challenges archive
    var archivedChallenges : List.List<Types.Challenge> = List.nil<Types.Challenge>();

    private func putArchivedChallenge(challengeEntry : Types.Challenge) : Bool {
        archivedChallenges := List.push<Types.Challenge>(challengeEntry, archivedChallenges);
        return true;
    };

    private func getArchivedChallenge(challengeId : Text) : ?Types.Challenge {
        return List.find<Types.Challenge>(archivedChallenges, func(challengeEntry: Types.Challenge) : Bool { challengeEntry.challengeId == challengeId } ); 
    };

    private func getArchivedChallenges() : [Types.Challenge] {
        return List.toArray<Types.Challenge>(archivedChallenges);
    };

    private func removeArchivedChallenge(challengeId : Text) : Bool {
        archivedChallenges := List.filter(archivedChallenges, func(challengeEntry: Types.Challenge) : Bool { challengeEntry.challengeId != challengeId });
        return true;
    };

    private func addArchivedChallenges(challengesToAdd : List.List<Types.Challenge>) : Bool {
        archivedChallenges := List.append<Types.Challenge>(challengesToAdd, archivedChallenges);
        return true;
    };

    // Admin functions to get all archived challenges and their count
    public shared query (msg) func getArchivedChallengesAdmin() : async Types.ChallengesResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        let archivedChallengesArray : [Types.Challenge] = getArchivedChallenges();

        return #Ok(archivedChallengesArray);
    };

    public shared query (msg) func getNumArchivedChallengesAdmin() : async Types.NatResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        let archivedChallengesArray : [Types.Challenge] = getArchivedChallenges();

        return #Ok(archivedChallengesArray.size());
    };

    var ARCHIVE_CHALLENGES_CANISTER_ID : Text = "474n2-qiaaa-aaaaf-qasoq-cai";

    public shared (msg) func setArchiveCanisterId(archive_canister_id : Text) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        ARCHIVE_CHALLENGES_CANISTER_ID := archive_canister_id;
        let authRecord = { auth = "You set the archive canister id for this canister." };
        return #Ok(authRecord);
    };

    var API_CANISTER_ID : Text = "bgm6p-5aaaa-aaaaf-qbzda-cai";

    public shared (msg) func setApiCanisterId(api_canister_id : Text) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        API_CANISTER_ID := api_canister_id;
        let authRecord = { auth = "You set the API canister id for this canister." };
        return #Ok(authRecord);
    };

    // Flag to coordinate migration (only one at a time)
    transient var IS_MIGRATING_CHALLENGES : Bool = false;

    public shared (msg) func resetIsMigratingChallengesFlagAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        IS_MIGRATING_CHALLENGES := false;
        let authRecord = { auth = "You set the flag to " # debug_show(IS_MIGRATING_CHALLENGES) };
        return #Ok(authRecord);
    };

    public query (msg) func getIsMigratingChallengesFlagAdmin() : async Types.FlagResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok({ flag = IS_MIGRATING_CHALLENGES });
    };

    private func removePromptCachesForChallenge(challenge : Types.Challenge) : Bool {
        D.print("GameState: removePromptCachesForChallenge - challenge: "# debug_show(challenge));
        let resultMainer = removeMainerPromptCacheForChallenge(challenge);
        D.print("GameState: removePromptCachesForChallenge - resultMainer: "# debug_show(resultMainer));
        let resultJudge = removeJudgePromptCacheForChallenge(challenge);
        D.print("GameState: removePromptCachesForChallenge - resultJudge: "# debug_show(resultJudge));
        return true;
    };

    private func migrateArchivedChallenges() : async Types.NatResult {
        if (IS_MIGRATING_CHALLENGES) {
            return #Err(#Other("Migration is already ongoing"));
        };
        try {
            IS_MIGRATING_CHALLENGES := true;

            let archivedChallengesArray : [Types.Challenge] = getArchivedChallenges();

            let archiveCanisterActor = actor(ARCHIVE_CHALLENGES_CANISTER_ID) : Types.ArchiveChallengesCanister_Actor;

            let input : Types.ChallengeMigrationInput = {
                challenges = archivedChallengesArray;
            };

            D.print("GameState: migrateArchivedChallenges - migrating challenges: "# debug_show(archivedChallengesArray.size()));
            let migrateResult : Types.ChallengeMigrationResult = await archiveCanisterActor.addChallenges(input);
            D.print("GameState: migrateArchivedChallenges - migrateResult: "# debug_show(migrateResult));
            switch (migrateResult) {
                case (#Ok(migrated)) {
                    D.print("GameState: migrateArchivedChallenges - migrated: "# debug_show(migrated));
                    // Remove prompt caches for the migrated challenges
                    let removalResult = Array.map<Types.Challenge, Bool>(archivedChallengesArray, removePromptCachesForChallenge);
                    D.print("GameState: migrateArchivedChallenges - removalResult: "# debug_show(removalResult));
                    // Reset archived challenges
                    archivedChallenges := List.nil<Types.Challenge>();
                    IS_MIGRATING_CHALLENGES := false;
                    return #Ok(archivedChallengesArray.size());            
                };
                case (#Err(migrationError)) {
                    IS_MIGRATING_CHALLENGES := false;
                    D.print("GameState: migrateArchivedChallenges - migrationError: "# debug_show(migrationError));
                    return #Err(#Other("Error during archived challenges migration: " # debug_show(migrationError)));
                };
                case (_) {
                    IS_MIGRATING_CHALLENGES := false;
                    return #Err(#FailedOperation);
                }
            };
        } catch (e) {
            IS_MIGRATING_CHALLENGES := false;
            D.print("GameState: migrateArchivedChallenges - error: " # Error.message(e));
            return #Err(#FailedOperation);
        } finally {
            IS_MIGRATING_CHALLENGES := false;        
        };
    };

    public shared (msg) func migrateArchivedChallengesAdmin() : async Types.NatResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        return await migrateArchivedChallenges();        
    };

    private func backupMainers() : async Types.NatResult {
        let mainersArray : [(Text, Types.OfficialMainerAgentCanister)] = Iter.toArray(mainerAgentCanistersStorage.entries());

        let archiveCanisterActor = actor(ARCHIVE_CHALLENGES_CANISTER_ID) : Types.ArchiveChallengesCanister_Actor;

        let input : Types.MainerBackupInput = {
            mainers = mainersArray;
        };

        D.print("GameState: backupMainers - backing up mAIners: "# debug_show(mainersArray.size()));
        let backupResult : Types.MainerBackupResult = await archiveCanisterActor.addMainersAdmin(input);
        D.print("GameState: backupMainers - backupResult: "# debug_show(backupResult));
        switch (backupResult) {
            case (#Ok(backedUp)) {
                D.print("GameState: backupMainers - backedUp: "# debug_show(backedUp));
                return #Ok(mainersArray.size());            
            };
            case (#Err(backupError)) {
                D.print("GameState: backupMainers - backupError: "# debug_show(backupError));
                return #Err(#Other("Error during backup of mAIners: " # debug_show(backupError)));
            };
            case (_) { return #Err(#FailedOperation); }
        };
    };

    public shared (msg) func backupMainersAdmin() : async Types.NatResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        return await backupMainers();        
    };

    // Challenges helper functions
    private func getRandomChallengeTopic(challengeTopicStatus : Types.ChallengeTopicStatus) : async ?Types.ChallengeTopic {
        D.print("GameState: getRandomChallengeTopic - challengeTopicStatus: " # debug_show(challengeTopicStatus));
        switch (challengeTopicStatus) {
            case (#Open) {
                let topicIds : [Text] = Iter.toArray(openChallengeTopicsStorage.keys());
                
                let numberOfTopics : Nat = topicIds.size();

                let randomInt : ?Int = await Utils.nextRandomInt(0, numberOfTopics-1);
                D.print("GameState: getRandomChallengeTopic - topicIds: " # debug_show(topicIds));
                D.print("GameState: getRandomChallengeTopic - numberOfTopics: " # debug_show(numberOfTopics));
                D.print("GameState: getRandomChallengeTopic - randomInt: " # debug_show(randomInt));
                switch (randomInt) {
                    case (?intToUse) {
                        D.print("GameState: getRandomChallengeTopic - intToUse: " # debug_show(intToUse));
                        return getOpenChallengeTopic(topicIds[Int.abs(intToUse)]);
                    };
                    case (_) { return null; };
                };
            };
            case (_) { return null; };
        };
    };

    private func getRoundRobinChallengeTopic(challengeTopicStatus : Types.ChallengeTopicStatus) : async ?Types.ChallengeTopic {
        D.print("GameState: getRoundRobinChallengeTopic - challengeTopicStatus: " # debug_show(challengeTopicStatus));
        switch (challengeTopicStatus) {
            case (#Open) {
                let topicIds : [Text] = Iter.toArray(openChallengeTopicsStorage.keys());
                
                let numberOfTopics : Nat = topicIds.size();
                
                // Return null if no topics are available
                if (numberOfTopics == 0) {
                    D.print("GameState: getRoundRobinChallengeTopic - no topics available");
                    return null;
                };

                // Use round-robin selection of the topic
                var selectedIndex : Nat = roundRobinTopicIndex % numberOfTopics;

                // Protect against overflow
                if (selectedIndex >= numberOfTopics) {
                    selectedIndex := 0;
                };

                // Update round-robin index for next call
                roundRobinTopicIndex := (roundRobinTopicIndex + 1) % numberOfTopics;

                // Protect against overflow
                if (roundRobinTopicIndex >= numberOfTopics) {
                    roundRobinTopicIndex := 0;
                };

                D.print("GameState: getRoundRobinChallengeTopic - topicIds: " # debug_show(topicIds));
                D.print("GameState: getRoundRobinChallengeTopic - numberOfTopics: " # debug_show(numberOfTopics));
                D.print("GameState: getRoundRobinChallengeTopic - selectedIndex: " # debug_show(selectedIndex));
                D.print("GameState: getRoundRobinChallengeTopic - next roundRobinTopicIndex: " # debug_show(roundRobinTopicIndex));
                
                return getOpenChallengeTopic(topicIds[selectedIndex]);
            };
            case (_) { return null; };
        };
    };

    private func getRoundRobinChallenge(challengeStatus : Types.ChallengeStatus) : async ?Types.Challenge {
        D.print("GameState: getRoundRobinChallenge - challengeStatus: " # debug_show(challengeStatus));
        switch (challengeStatus) {
            case (#Open) {
                let challengeIds : [Text] = Iter.toArray(openChallengesStorage.keys());
                
                let numberOfChallenges : Nat = challengeIds.size();
                
                // Return null if no challenges are available
                if (numberOfChallenges == 0) {
                    D.print("GameState: getRoundRobinChallenge - no challenges available");
                    return null;
                };

                // Use round-robin selection of the challenge
                var selectedIndex : Nat = roundRobinChallengeIndex % numberOfChallenges;

                // Protect against overflow
                if (selectedIndex >= numberOfChallenges) {
                    selectedIndex := 0;
                };

                // Update round-robin index for next call
                roundRobinChallengeIndex := (roundRobinChallengeIndex + 1) % numberOfChallenges;

                // Protect against overflow
                if (roundRobinChallengeIndex >= numberOfChallenges) {
                    roundRobinChallengeIndex := 0;
                };

                D.print("GameState: getRoundRobinChallenge - challengeIds: " # debug_show(challengeIds));
                D.print("GameState: getRoundRobinChallenge - numberOfChallenges: " # debug_show(numberOfChallenges));
                D.print("GameState: getRoundRobinChallenge - selectedIndex: " # debug_show(selectedIndex));
                D.print("GameState: getRoundRobinChallenge - next roundRobinChallengeIndex: " # debug_show(roundRobinChallengeIndex));
                
                return getOpenChallenge(challengeIds[selectedIndex]);
            };
            case (_) { return null; };
        };
    };

    private func getRandomChallenge(challengeStatus : Types.ChallengeStatus) : async ?Types.Challenge {
        D.print("GameState: getRandomChallenge - challengeStatus: " # debug_show(challengeStatus));
        switch (challengeStatus) {
            case (#Open) {
                let challengeIds : [Text] = Iter.toArray(openChallengesStorage.keys());
                
                let numberOfChallenges : Nat = challengeIds.size();

                let randomInt : ?Int = await Utils.nextRandomInt(0, numberOfChallenges-1);
                D.print("GameState: getRandomChallenge - challengeIds: " # debug_show(challengeIds));
                D.print("GameState: getRandomChallenge - numberOfChallenges: " # debug_show(numberOfChallenges));
                D.print("GameState: getRandomChallenge - randomInt: " # debug_show(randomInt));
                switch (randomInt) {
                    case (?intToUse) {
                        D.print("GameState: getRandomChallenge - intToUse: " # debug_show(intToUse));
                        return getOpenChallenge(challengeIds[Int.abs(intToUse)]);
                    };
                    case (_) { return null; };
                };
            };
            case (_) { return null; };
        };
    };

    private func verifyChallenge(challengeStatus : Types.ChallengeStatus, challengeId: Text) : Bool {
        switch (challengeStatus) {
            case (#Open) {
                switch (getOpenChallenge(challengeId)) {
                    case (null) { return false; };
                    case (?challengeEntry) { return true; };
                };
            };
            case (#Closed) {
                switch (getClosedChallenge(challengeId)) {
                    case (null) { return false; };
                    case (?challengeEntry) { return true; };
                };
            };
            case (#Archived) {
                switch (getArchivedChallenge(challengeId)) {
                    case (null) { return false; };
                    case (?challengeEntry) { return true; };
                };
            };
            case (_) { return false; };
        };
    };

    // Hashmap for mAIner prompt & prompt cache storage, key=mainerPromptId
    var mainerPromptsStable : [(Text, Types.MainerPrompt)] = [];
    transient var mainerPrompts : HashMap.HashMap<Text, Types.MainerPrompt> = HashMap.HashMap(0, Text.equal, Text.hash);

    // Emepheral Hashmap for mAIner prompt cache upload buffers for chunked uploads, key=mainerPromptId
    transient var mainerPromptCacheUploadBuffers : HashMap.HashMap<Text, Buffer.Buffer<Blob>> = HashMap.HashMap(0, Text.equal, Text.hash);

    private func removeMainerPromptCacheForChallenge(challenge : Types.Challenge) : Bool {
        D.print("GameState: removeMainerPromptCacheForChallenge - challenge.mainerPromptId: "# debug_show(challenge.mainerPromptId));
        let result = mainerPrompts.delete(challenge.mainerPromptId);
        D.print("GameState: removeMainerPromptCacheForChallenge - result: "# debug_show(result));
        return true;
    };

    // Function to be called by Challenger to start upload of the mainer prompt & prompt cache
    public shared (msg) func startUploadMainerPromptCache() : async Types.StartUploadMainerPromptCacheRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };

        // Only official Challenger canisters may call this
        switch (getChallengerCanister(Principal.toText(msg.caller))) {
            case (null) { return #Err(#Unauthorized); };
            case (?challengerEntry) {
                // Verify consistency of the caller
                if (challengerEntry.address != Principal.toText(msg.caller)) {
                    return #Err(#Unauthorized);
                };

                mainerPromptIdCounter += 1;
                let mainerPromptId : Text = Nat.toText(mainerPromptIdCounter);
                D.print("GameState: startUploadMainerPromptCache - mainerPromptId: " # debug_show(mainerPromptId));

                // Initialize the prompt cache upload session for this Challenge
                let mainerPromptCacheUploadBuffer : Buffer.Buffer<Blob> = Buffer.Buffer<Blob>(0);
                mainerPromptCacheUploadBuffers.put(mainerPromptId, mainerPromptCacheUploadBuffer);
                
                return #Ok({ mainerPromptId = mainerPromptId });
            };             
        };
    };

    // Function to be called by Challenger to upload a chunk of the mAIner prompt cache for a given challenge
    public shared (msg) func uploadMainerPromptCacheBytesChunk(uploadMainerPromptCacheBytesChunkInput: Types.UploadMainerPromptCacheBytesChunkInput) : async Types.StatusCodeRecordResult {
        let mainerPromptId: Text = uploadMainerPromptCacheBytesChunkInput.mainerPromptId;
        let bytesChunk : Blob = uploadMainerPromptCacheBytesChunkInput.bytesChunk;
        let chunkID : Nat = uploadMainerPromptCacheBytesChunkInput.chunkID;

        D.print("GameState: uploadMainerPromptCacheBytesChunk - mainerPromptId: " # debug_show(mainerPromptId) # ", chunkID : " # debug_show(chunkID));
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };

        // Only official Challenger canisters may call this
        switch (getChallengerCanister(Principal.toText(msg.caller))) {
            case (null) { return #Err(#Unauthorized); };
            case (?challengerEntry) {
                // Verify consistency of the caller
                if (challengerEntry.address != Principal.toText(msg.caller)) {
                    return #Err(#Unauthorized);
                };

                switch (mainerPromptCacheUploadBuffers.get(mainerPromptId)) {
                    case (null) { return #Err(#Other("No upload buffer found for mainerPromptId: " # mainerPromptId # "first call: startUploadMainerPromptCache")); };
                    case (?mainerPromptCacheUploadBuffer) { 
                        let expectedChunkID = mainerPromptCacheUploadBuffer.size();
                        // Only process if this is the expected next chunk or a retry of a previous chunk
                        if (chunkID < expectedChunkID) {
                            // This is a retry of a chunk we've already processed
                            return #Ok({ status_code = 200 });
                        } else if (chunkID == expectedChunkID) {
                            // This is the expected next chunk, so process it
                            mainerPromptCacheUploadBuffer.add(bytesChunk);
                            return #Ok({ status_code = 200 });
                        } else {
                            // This is a chunk ahead of what we expect (gap in sequence)
                            return #Err(#Other("Chunk ID " # Nat.toText(chunkID) # " is ahead of the expected chunk ID " # Nat.toText(expectedChunkID)));
                        };
                    };
                };
            };             
        };
    };

    // Function to be called by Challenger to finish upload of the mainer prompt cache & store it with prompt text and sha256
    public shared (msg) func finishUploadMainerPromptCache(finishUploadMainerPromptCacheInput : Types.FinishUploadMainerPromptCacheInput) : async Types.StatusCodeRecordResult {
        let mainerPromptId: Text = finishUploadMainerPromptCacheInput.mainerPromptId;
        let promptText: Text = finishUploadMainerPromptCacheInput.promptText;
        let promptCacheSha256: Text = finishUploadMainerPromptCacheInput.promptCacheSha256;
        let promptCacheFilename: Text = finishUploadMainerPromptCacheInput.promptCacheFilename;

        D.print("GameState: finishUploadMainerPromptCache - mainerPromptId: " # debug_show(mainerPromptId));
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };

        // Only official Challenger canisters may call this
        switch (getChallengerCanister(Principal.toText(msg.caller))) {
            case (null) { return #Err(#Unauthorized); };
            case (?challengerEntry) {
                // Verify consistency of the caller
                if (challengerEntry.address != Principal.toText(msg.caller)) {
                    return #Err(#Unauthorized);
                };

                switch (mainerPromptCacheUploadBuffers.get(mainerPromptId)) {
                    case (null) { return #Err(#Other("No upload buffer found for mainerPromptId: " # mainerPromptId)); };
                    case (?mainerPromptCacheUploadBuffer) { 
                        // Store the mAIner prompt & cache & sha256 for this Challenge
                        let mainerPrompt : Types.MainerPrompt = {
                            promptText = promptText;
                            promptCacheSha256 = promptCacheSha256;
                            promptCacheFilename = promptCacheFilename;
                            promptCacheNumberOfChunks = mainerPromptCacheUploadBuffer.size();
                            promptCacheChunks = Buffer.toArray<Blob>(mainerPromptCacheUploadBuffer);
                        };
                        D.print("GameState: finishUploadMainerPromptCache - Storing mainerPrompt for mainerPromptId: " # debug_show(mainerPromptId) # "\n" #
                            "promptText: " # debug_show(promptText) # "\n" #
                            "promptCacheSha256: " # debug_show(promptCacheSha256));
                        mainerPrompts.put(mainerPromptId, mainerPrompt);

                        // Delete the prompt cache upload buffer for this Challenge
                        let _ = mainerPromptCacheUploadBuffers.remove(mainerPromptId);

                        return #Ok({ status_code = 200 });
                    };
                };
            };             
        };
    };

    // Function to be called by mAIner to get the mainer prompt info
    public shared query (msg) func getMainerPromptInfo(mainerPromptId : Text) : async Types.MainerPromptInfoResult {
        D.print("GameState: getMainerPromptInfo - mainerPromptId: " # debug_show(mainerPromptId));
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (PAUSE_PROTOCOL) {
            return #Err(#Other("Protocol is currently paused"));
        };

        // Only official mAIner canisters may call this
        switch (getMainerAgentCanister(Principal.toText(msg.caller))) {
            case (null) { return #Err(#Unauthorized); };
            case (?mainerAgentEntry) {
                // Verify consistency of the caller
                if (mainerAgentEntry.address != Principal.toText(msg.caller)) {
                    return #Err(#Unauthorized);
                };
                
                switch (mainerPrompts.get(mainerPromptId)) {
                    case (null) { return #Err(#Other("No mainerPrompt found for mainerPromptId: " # mainerPromptId)); };
                    case (?mainerPrompt) { 
                        // Store the mAIner prompt & cache & sha256 for this Challenge
                        let mainerPromptInfo : Types.MainerPromptInfo = {
                            promptText = mainerPrompt.promptText;
                            promptCacheSha256 = mainerPrompt.promptCacheSha256;
                            promptCacheFilename = mainerPrompt.promptCacheFilename;
                            promptCacheNumberOfChunks = mainerPrompt.promptCacheNumberOfChunks;
                        };
                        D.print("GameState: getMainerPromptInfo - Returning mainerPromptInfo for mainerPromptId: " # debug_show(mainerPromptId) # "\n" #
                            "mainerPromptInfo: " # debug_show(mainerPromptInfo) );
                        return #Ok(mainerPromptInfo);
                    };
                };
            };             
        };
    };

    // Function to be called by mAIner to get the mainer prompt cache in chunks
    public shared query (msg) func downloadMainerPromptCacheBytesChunk(downloadMainerPromptCacheBytesChunkInput : Types.DownloadMainerPromptCacheBytesChunkInput) : async Types.DownloadMainerPromptCacheBytesChunkRecordResult {
        D.print("GameState: downloadMainerPromptCacheBytesChunk.");
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (PAUSE_PROTOCOL) {
            return #Err(#Other("Protocol is currently paused"));
        };

        // Only official mAIner canisters may call this
        switch (getMainerAgentCanister(Principal.toText(msg.caller))) {
            case (null) { return #Err(#Unauthorized); };
            case (?mainerAgentEntry) {
                // Verify consistency of the caller
                if (mainerAgentEntry.address != Principal.toText(msg.caller)) {
                    return #Err(#Unauthorized);
                };

                let mainerPromptId: Text = downloadMainerPromptCacheBytesChunkInput.mainerPromptId;
                let chunkID : Nat = downloadMainerPromptCacheBytesChunkInput.chunkID;
                
                switch (mainerPrompts.get(mainerPromptId)) {
                    case (null) { return #Err(#Other("No mainerPrompt found for mainerPromptId: " # mainerPromptId)); };
                    case (?mainerPrompt) { 
                        let promptCacheChunks : [Blob] = mainerPrompt.promptCacheChunks;
                        if (chunkID >= promptCacheChunks.size()) {
                            return #Err(#Other("Chunk ID " # Nat.toText(chunkID) # " is out of range for mainerPromptId: " # mainerPromptId));
                        };
                        let chunk : Blob = promptCacheChunks[chunkID];
                        let downloadMainerPromptCacheBytesChunkRecord : Types.DownloadMainerPromptCacheBytesChunkRecord = {
                            mainerPromptId : Text = mainerPromptId;
                            chunkID : Nat = chunkID;
                            bytesChunk : Blob = chunk;
                        };

                        return #Ok(downloadMainerPromptCacheBytesChunkRecord);
                    };
                };
            };             
        };
    };

    // Hashmap for Judge prompt & prompt cache storage, key=judgePromptId
    var judgePromptsStable : [(Text, Types.JudgePrompt)] = [];
    transient var judgePrompts : HashMap.HashMap<Text, Types.JudgePrompt> = HashMap.HashMap(0, Text.equal, Text.hash);

    // Emepheral Hashmap for Judge prompt cache upload buffers for chunked uploads, key=judgePromptId
    transient var judgePromptCacheUploadBuffers : HashMap.HashMap<Text, Buffer.Buffer<Blob>> = HashMap.HashMap(0, Text.equal, Text.hash);

    private func removeJudgePromptCacheForChallenge(challenge : Types.Challenge) : Bool {
        D.print("GameState: removeJudgePromptCacheForChallenge - challenge.judgePromptId: "# debug_show(challenge.judgePromptId));
        let result = judgePrompts.delete(challenge.judgePromptId);
        D.print("GameState: removeJudgePromptCacheForChallenge - result: "# debug_show(result));
        return true;
    };

    // Function to be called by Challenger to start upload of the Judge prompt & prompt cache
    public shared (msg) func startUploadJudgePromptCache() : async Types.StartUploadJudgePromptCacheRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };

        // Only official Challenger canisters may call this
        switch (getChallengerCanister(Principal.toText(msg.caller))) {
            case (null) { return #Err(#Unauthorized); };
            case (?challengerEntry) {
                // Verify consistency of the caller
                if (challengerEntry.address != Principal.toText(msg.caller)) {
                    return #Err(#Unauthorized);
                };

                judgePromptIdCounter += 1;
                let judgePromptId : Text = Nat.toText(judgePromptIdCounter);
                D.print("GameState: startUploadJudgePromptCache - judgePromptId: " # debug_show(judgePromptId));

                // Initialize the prompt cache upload session for this Challenge
                let judgePromptCacheUploadBuffer : Buffer.Buffer<Blob> = Buffer.Buffer<Blob>(0);
                judgePromptCacheUploadBuffers.put(judgePromptId, judgePromptCacheUploadBuffer);
                
                return #Ok({ judgePromptId = judgePromptId });
            };             
        };
    };

    // Function to be called by Challenger to upload a chunk of the Judge prompt cache for a given challenge
    public shared (msg) func uploadJudgePromptCacheBytesChunk(uploadJudgePromptCacheBytesChunkInput: Types.UploadJudgePromptCacheBytesChunkInput) : async Types.StatusCodeRecordResult {
        let judgePromptId: Text = uploadJudgePromptCacheBytesChunkInput.judgePromptId;
        let bytesChunk : Blob = uploadJudgePromptCacheBytesChunkInput.bytesChunk;
        let chunkID : Nat = uploadJudgePromptCacheBytesChunkInput.chunkID;

        D.print("GameState: uploadJudgePromptCacheBytesChunk - judgePromptId: " # debug_show(judgePromptId) # ", chunkID : " # debug_show(chunkID));
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };

        // Only official Challenger canisters may call this
        switch (getChallengerCanister(Principal.toText(msg.caller))) {
            case (null) { return #Err(#Unauthorized); };
            case (?challengerEntry) {
                // Verify consistency of the caller
                if (challengerEntry.address != Principal.toText(msg.caller)) {
                    return #Err(#Unauthorized);
                };

                switch (judgePromptCacheUploadBuffers.get(judgePromptId)) {
                    case (null) { return #Err(#Other("No upload buffer found for judgePromptId: " # judgePromptId # "first call: startUploadJudgePromptCache")); };
                    case (?judgePromptCacheUploadBuffer) { 
                        let expectedChunkID = judgePromptCacheUploadBuffer.size();
                        // Only process if this is the expected next chunk or a retry of a previous chunk
                        if (chunkID < expectedChunkID) {
                            // This is a retry of a chunk we've already processed
                            return #Ok({ status_code = 200 });
                        } else if (chunkID == expectedChunkID) {
                            // This is the expected next chunk, so process it
                            judgePromptCacheUploadBuffer.add(bytesChunk);
                            return #Ok({ status_code = 200 });
                        } else {
                            // This is a chunk ahead of what we expect (gap in sequence)
                            return #Err(#Other("Chunk ID " # Nat.toText(chunkID) # " is ahead of the expected chunk ID " # Nat.toText(expectedChunkID)));
                        };
                    };
                };
            };             
        };
    };

    // Function to be called by Challenger to finish upload of the Judge prompt cache & store it with prompt text and sha256
    public shared (msg) func finishUploadJudgePromptCache(finishUploadJudgePromptCacheInput : Types.FinishUploadJudgePromptCacheInput) : async Types.StatusCodeRecordResult {
        let judgePromptId: Text = finishUploadJudgePromptCacheInput.judgePromptId;
        let promptText: Text = finishUploadJudgePromptCacheInput.promptText;
        let promptCacheSha256: Text = finishUploadJudgePromptCacheInput.promptCacheSha256;
        let promptCacheFilename: Text = finishUploadJudgePromptCacheInput.promptCacheFilename;

        D.print("GameState: finishUploadJudgePromptCache - judgePromptId: " # debug_show(judgePromptId));
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };

        // Only official Challenger canisters may call this
        switch (getChallengerCanister(Principal.toText(msg.caller))) {
            case (null) { return #Err(#Unauthorized); };
            case (?challengerEntry) {
                // Verify consistency of the caller
                if (challengerEntry.address != Principal.toText(msg.caller)) {
                    return #Err(#Unauthorized);
                };

                switch (judgePromptCacheUploadBuffers.get(judgePromptId)) {
                    case (null) { return #Err(#Other("No upload buffer found for judgePromptId: " # judgePromptId)); };
                    case (?judgePromptCacheUploadBuffer) { 
                        // Store the Judge prompt & cache & sha256 for this Challenge
                        let judgePrompt : Types.JudgePrompt = {
                            promptText = promptText;
                            promptCacheSha256 = promptCacheSha256;
                            promptCacheFilename = promptCacheFilename;
                            promptCacheNumberOfChunks = judgePromptCacheUploadBuffer.size();
                            promptCacheChunks = Buffer.toArray<Blob>(judgePromptCacheUploadBuffer);
                        };
                        D.print("GameState: finishUploadJudgePromptCache - Storing judgePrompt for judgePromptId: " # debug_show(judgePromptId) # "\n" #
                            "promptText: " # debug_show(promptText) # "\n" #
                            "promptCacheSha256: " # debug_show(promptCacheSha256));
                        judgePrompts.put(judgePromptId, judgePrompt);

                        // Delete the prompt cache upload buffer for this Challenge
                        let _ = judgePromptCacheUploadBuffers.remove(judgePromptId);

                        return #Ok({ status_code = 200 });
                    };
                };
            };             
        };
    };

    // Function to be called by Judge to get the judge prompt info
    public shared query (msg) func getJudgePromptInfo(judgePromptId : Text) : async Types.JudgePromptInfoResult {
        D.print("GameState: getJudgePromptInfo - judgePromptId: " # debug_show(judgePromptId));
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (PAUSE_PROTOCOL) {
            return #Err(#Other("Protocol is currently paused"));
        };

        // Only official Judge canisters may call this
        switch (getJudgeCanister(Principal.toText(msg.caller))) {
            case (null) { return #Err(#Unauthorized); };
            case (?judgeEntry) {
                // Verify consistency of the caller
                if (judgeEntry.address != Principal.toText(msg.caller)) {
                    return #Err(#Unauthorized);
                };
                
                switch (judgePrompts.get(judgePromptId)) {
                    case (null) { return #Err(#Other("No judgePrompt found for judgePromptId: " # judgePromptId)); };
                    case (?judgePrompt) { 
                        // Store the Judge prompt & cache & sha256 for this Challenge
                        let judgePromptInfo : Types.JudgePromptInfo = {
                            promptText = judgePrompt.promptText;
                            promptCacheSha256 = judgePrompt.promptCacheSha256;
                            promptCacheFilename = judgePrompt.promptCacheFilename;
                            promptCacheNumberOfChunks = judgePrompt.promptCacheNumberOfChunks;
                        };
                        D.print("GameState: getJudgePromptInfo - Returning judgePromptInfo for judgePromptId: " # debug_show(judgePromptId) );
                        return #Ok(judgePromptInfo);
                    };
                };
            };             
        };
    };

    // Function to be called by Judge to get the judge prompt cache in chunks
    public shared query (msg) func downloadJudgePromptCacheBytesChunk(downloadJudgePromptCacheBytesChunkInput : Types.DownloadJudgePromptCacheBytesChunkInput) : async Types.DownloadJudgePromptCacheBytesChunkRecordResult {
        D.print("GameState: downloadJudgePromptCacheBytesChunk.");
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (PAUSE_PROTOCOL) {
            return #Err(#Other("Protocol is currently paused"));
        };

        // Only official Judge canisters may call this
        switch (getJudgeCanister(Principal.toText(msg.caller))) {
            case (null) { return #Err(#Unauthorized); };
            case (?judgeEntry) {
                // Verify consistency of the caller
                if (judgeEntry.address != Principal.toText(msg.caller)) {
                    return #Err(#Unauthorized);
                };

                let judgePromptId: Text = downloadJudgePromptCacheBytesChunkInput.judgePromptId;
                let chunkID : Nat = downloadJudgePromptCacheBytesChunkInput.chunkID;
                
                switch (judgePrompts.get(judgePromptId)) {
                    case (null) { return #Err(#Other("No judgePrompt found for judgePromptId: " # judgePromptId)); };
                    case (?judgePrompt) { 
                        let promptCacheChunks : [Blob] = judgePrompt.promptCacheChunks;
                        if (chunkID >= promptCacheChunks.size()) {
                            return #Err(#Other("Chunk ID " # Nat.toText(chunkID) # " is out of range for judgePromptId: " # judgePromptId));
                        };
                        let chunk : Blob = promptCacheChunks[chunkID];
                        let downloadJudgePromptCacheBytesChunkRecord : Types.DownloadJudgePromptCacheBytesChunkRecord = {
                            judgePromptId : Text = judgePromptId;
                            chunkID : Nat = chunkID;
                            bytesChunk : Blob = chunk;
                        };

                        return #Ok(downloadJudgePromptCacheBytesChunkRecord);
                    };
                };
            };             
        };
    };

    // Submissions to challenges
    var submissionsStorageStable : [(Text, Types.ChallengeResponseSubmission)] = [];
    transient var submissionsStorage : HashMap.HashMap<Text, Types.ChallengeResponseSubmission> = HashMap.HashMap(0, Text.equal, Text.hash);

    // Queue for open submissions (status = #Submitted) for efficient retrieval by Judge
    var openSubmissionsQueueStable : [Text] = [];
    transient var openSubmissionsQueue : Buffer.Buffer<Text> = Buffer.Buffer<Text>(0);

    private func putSubmission(submissionId : Text, submissionEntry : Types.ChallengeResponseSubmission) : Bool {
        if (submissionEntry.submissionId != submissionId) {
            D.print("GameState: putSubmission - ERROR: submissionId does not match submissionEntry.submissionId"); 
            return false;
        };
        submissionsStorage.put(submissionId, submissionEntry);
        
        // Add to openSubmissionsQueue if status is #Submitted
        switch (submissionEntry.submissionStatus) {
            case (#Submitted) {
                openSubmissionsQueue.add(submissionId);
                D.print("GameState: putSubmission - Added submission " # submissionId # " to openSubmissionsQueue");
            };
            case (_) {}; // Do nothing for other statuses
        };
        
        return true;
    };

    private func getSubmission(submissionId : Text) : ?Types.ChallengeResponseSubmission {
        switch (submissionsStorage.get(submissionId)) {
            case (null) { return null; };
            case (?submissionEntry) { return ?submissionEntry; };
        };
    };

    private func getSubmissions() : [Types.ChallengeResponseSubmission] {
        return Iter.toArray(submissionsStorage.vals());
    };

    private func getOpenSubmissions() : [Types.ChallengeResponseSubmission] {
        return Iter.toArray(Iter.filter(submissionsStorage.vals(), func(submission: Types.ChallengeResponseSubmission) : Bool {
            switch (submission.submissionStatus) {
            case (#Submitted) { true };
            case (_) { false };
            }
        }));
    };

     private func getOpenSubmissionsForOpenChallenges() : [Types.ChallengeResponseSubmission] {
        // Use the queue for efficient retrieval - O(m) where m = queue size, not O(n) where n = all submissions
        let buffer = Buffer.Buffer<Types.ChallengeResponseSubmission>(openSubmissionsQueue.size());
        
        for (submissionId in openSubmissionsQueue.vals()) {
            switch (getSubmission(submissionId)) {
                case (null) {
                    // Submission doesn't exist, skip it
                };
                case (?submission) {
                    // Verify submission is still #Submitted and challenge is still open
                    if (submission.submissionStatus == #Submitted and verifyChallenge(#Open, submission.challengeId)) {
                        buffer.add(submission);
                    };
                };
            };
        };
        
        return Buffer.toArray(buffer);
    };

    private func removeSubmission(submissionId : Text) : Bool {
        switch (submissionsStorage.get(submissionId)) {
            case (null) { return false; };
            case (?submissionEntry) {
                let removeResult = submissionsStorage.remove(submissionId);
                return true;
            };
        };
    };

    // Internal function to initialize the open submissions queue from existing storage
    private func initializeOpenSubmissionsQueueFromStorage() : Nat {
        // Clear existing queue to avoid duplicates
        openSubmissionsQueue.clear();
        
        var countAdded = 0;
        
        // Iterate through all submissions and add those with #Submitted status
        for ((submissionId, submission) in submissionsStorage.entries()) {
            switch (submission.submissionStatus) {
                case (#Submitted) {
                    // Only add submissions for open challenges
                    if (verifyChallenge(#Open, submission.challengeId)) {
                        openSubmissionsQueue.add(submissionId);
                        countAdded += 1;
                        D.print("GameState: initializeOpenSubmissionsQueue - Added submission " # submissionId # " to queue");
                    };
                };
                case (_) {}; // Skip other statuses
            };
        };
        
        D.print("GameState: initializeOpenSubmissionsQueue - Initialized with " # Nat.toText(countAdded) # " submissions");
        return countAdded;
    };

    // Admin function to manually initialize the open submissions queue
    public shared (msg) func initializeOpenSubmissionsQueueAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        
        let countAdded = initializeOpenSubmissionsQueueFromStorage();
        
        let authRecord = { 
            auth = "Initialized queue with " # Nat.toText(countAdded) # " open submissions. Total queue size: " # Nat.toText(openSubmissionsQueue.size())
        };
        return #Ok(authRecord);
    };

    var archivedSubmissions : [Types.ChallengeResponseSubmission] = [];

    public shared (msg) func archiveSubmissionsAdmin() : async Types.NatResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let thresholdOfDaysInNanoseconds = 3 * 24 * 60 * 60 * 1_000_000_000; // 3 days (UI might query for submissions up to 3 days old)
        let timestampThreshold = Nat64.fromNat(Int.abs(Time.now() - thresholdOfDaysInNanoseconds));
        archivedSubmissions := Iter.toArray(Iter.filter(submissionsStorage.vals(), func(submission: Types.ChallengeResponseSubmission) : Bool {
            if (submission.submittedTimestamp < timestampThreshold) {
                // Submission is old, so archive
                return true;                
            };
            return false;
        }));
        return #Ok(archivedSubmissions.size());
    };

    public shared (msg) func cleanSubmissionsAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let initialSubmissionsSize : Nat = submissionsStorage.size();
        for (submission in archivedSubmissions.vals()) {
            // Remove the entry from the general submissions HashMap
            ignore submissionsStorage.remove(submission.submissionId);
        };
        let finalSubmissionsSize : Nat = submissionsStorage.size();
        let authRecord = { auth = "initialSubmissionsSize: " # debug_show(initialSubmissionsSize) # "; finalSubmissionsSize: " # debug_show(finalSubmissionsSize) };
        return #Ok(authRecord);
    };

    public shared query (msg) func getNumArchivedSubmissionsAdmin() : async Types.NatResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(archivedSubmissions.size());
    };

    var NUM_SUBMISSIONS_TO_MIGRATE : Nat = 100;
    
    public shared (msg) func setNumSubmissionsToMigrateAdmin(newNum : Nat) : async Types.NatResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        NUM_SUBMISSIONS_TO_MIGRATE := newNum;
        return #Ok(NUM_SUBMISSIONS_TO_MIGRATE);
    };

    public shared query (msg) func getNumSubmissionsToMigrateAdmin() : async Types.NatResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(NUM_SUBMISSIONS_TO_MIGRATE);
    };

    public shared (msg) func migrateSubmissionsAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let initialArchivedSubmissionsSize : Nat = archivedSubmissions.size();
        // Take submissions from archivedSubmissions, and migrate them to the archive canister
        let submissionsToMigrateArray = Array.take<Types.ChallengeResponseSubmission>(archivedSubmissions, NUM_SUBMISSIONS_TO_MIGRATE);

        let archiveCanisterActor = actor(ARCHIVE_CHALLENGES_CANISTER_ID) : Types.ArchiveChallengesCanister_Actor;

        let input : Types.SubmissionMigrationInput = {
            submissions = submissionsToMigrateArray;
        };

        D.print("GameState: migrateSubmissionsAdmin - migrating submissions: "# debug_show(submissionsToMigrateArray.size()));
        let migrateResult : Types.SubmissionMigrationResult = await archiveCanisterActor.addSubmissions(input);
        D.print("GameState: migrateSubmissionsAdmin - migrateResult: "# debug_show(migrateResult));
        switch (migrateResult) {
            case (#Ok(migrated)) {
                D.print("GameState: migrateSubmissionsAdmin - migrated: "# debug_show(migrated));
                // Remove the migrated submissions from archivedSubmissions
                archivedSubmissions := Iter.toArray(Array.slice<Types.ChallengeResponseSubmission>(
                    archivedSubmissions,
                    submissionsToMigrateArray.size(),
                    archivedSubmissions.size()
                ));   
            };
            case (#Err(migrationError)) {
                D.print("GameState: migrateSubmissionsAdmin - migrationError: "# debug_show(migrationError));
                return #Err(#Other("Error during archived submissions migration: " # debug_show(migrationError)));
            };
            case (_) {
                return #Err(#FailedOperation);
            }
        };
        let finalArchivedSubmissionsSize : Nat = archivedSubmissions.size();
        let authRecord = { auth = "Submissions migrated. initialArchivedSubmissionsSize: " # debug_show(initialArchivedSubmissionsSize) # "; finalArchivedSubmissionsSize: " # debug_show(finalArchivedSubmissionsSize) };
        return #Ok(authRecord);
    };    

    // Admin functions to get all open submissions
    public shared query (msg) func getOpenSubmissionsAdmin() : async Types.ChallengeResponseSubmissionsResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let openSubmissions : [Types.ChallengeResponseSubmission] = getOpenSubmissions();
        return #Ok(openSubmissions);
    };

    public shared query (msg) func getNumOpenSubmissionsAdmin() : async Types.NatResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let openSubmissions : [Types.ChallengeResponseSubmission] = getOpenSubmissions();
        return #Ok(openSubmissions.size());
    };

    public shared query (msg) func getOpenSubmissionsForOpenChallengesAdmin() : async Types.ChallengeResponseSubmissionsResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let openSubmissions : [Types.ChallengeResponseSubmission] = getOpenSubmissionsForOpenChallenges();
        return #Ok(openSubmissions);
    };

    public shared query (msg) func getNumOpenSubmissionsForOpenChallengesAdmin() : async Types.NatResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let openSubmissions : [Types.ChallengeResponseSubmission] = getOpenSubmissionsForOpenChallenges();
        return #Ok(openSubmissions.size());
    };
    
    // Admin function to get the open submissions queue size (efficient O(1) operation)
    public shared query (msg) func getOpenSubmissionsQueueSizeAdmin() : async Types.NatResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(openSubmissionsQueue.size());
    };

    // Admin function to clean the open submissions queue by removing non-Submitted entries
    public shared (msg) func cleanOpenSubmissionsQueueAdmin() : async Types.NatResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        
        let initialSize = openSubmissionsQueue.size();
        
        // Filter the queue in place, keeping only valid submissions
        openSubmissionsQueue.filterEntries(func(_, submissionId) : Bool {
            switch (getSubmission(submissionId)) {
                case (null) {
                    // Submission doesn't exist, remove from queue
                    D.print("GameState: cleanOpenSubmissionsQueueAdmin - Removed non-existent submission " # submissionId);
                    false
                };
                case (?submission) {
                    // Check if submission is still in Submitted status
                    switch (submission.submissionStatus) {
                        case (#Submitted) {
                            // Keep this submission in the queue
                            true
                        };
                        case (_) {
                            // Remove submissions with any other status
                            D.print("GameState: cleanOpenSubmissionsQueueAdmin - Removed submission " # submissionId # " with status: " # debug_show(submission.submissionStatus));
                            false
                        };
                    };
                };
            };
        });
        
        let finalSize = openSubmissionsQueue.size();
        D.print("GameState: cleanOpenSubmissionsQueueAdmin - Initial size: " # Nat.toText(initialSize) # ", final size: " # Nat.toText(finalSize));
        return #Ok(finalSize);
    };

    // Winner declaration per challenge id
    var winnerDeclarationForChallengeStable : [(Text, Types.ChallengeWinnerDeclaration)] = [];
    transient var winnerDeclarationForChallenge : HashMap.HashMap<Text, Types.ChallengeWinnerDeclaration> = HashMap.HashMap(0, Text.equal, Text.hash);
  
    private func putWinnerDeclarationForChallenge(challengeId : Text, challengeWinnerDeclaration : Types.ChallengeWinnerDeclaration) : Bool {
        winnerDeclarationForChallenge.put(challengeId, challengeWinnerDeclaration);
        return true;
    };

    private func getWinnerDeclarationForChallenge(challengeId : Text) : ?Types.ChallengeWinnerDeclaration {
        switch (winnerDeclarationForChallenge.get(challengeId)) {
            case (null) { return null; };
            case (?challengeEntry) { return ?challengeEntry; };
        };
    };

    private func getWinnersForRecentChallenges() : [Types.ChallengeWinnerDeclaration] {
        let recentChallenges : [Types.Challenge] = getClosedChallenges();
        let recentChallengesIter : Iter.Iter<Types.Challenge> = Iter.fromArray(recentChallenges);
        var returnList : List.List<Types.ChallengeWinnerDeclaration> = List.nil<Types.ChallengeWinnerDeclaration>();
        for (challenge in recentChallengesIter) {
            switch (getWinnerDeclarationForChallenge(challenge.challengeId)) {
                case (null) { };
                case (?challengeEntry) { returnList := List.push<Types.ChallengeWinnerDeclaration>(challengeEntry, returnList); };
            };
        };
        return List.toArray<Types.ChallengeWinnerDeclaration>(returnList);
    };

    public shared (msg) func migrateWinnerDeclarationsAdmin(challengeIdsToMigrate : [Text]) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let initialWinnerDeclarationsSize : Nat = winnerDeclarationForChallenge.size();
        // Get winner declarations for the challenge ids
        var winnerDeclarationsToMigrate : List.List<Types.ChallengeWinnerDeclaration> = List.nil<Types.ChallengeWinnerDeclaration>();
        for (challengeId in challengeIdsToMigrate.vals()) {
            switch (winnerDeclarationForChallenge.get(challengeId)) {
                case (null) { };
                case (?challengeEntry) { winnerDeclarationsToMigrate := List.push<Types.ChallengeWinnerDeclaration>(challengeEntry, winnerDeclarationsToMigrate); };
            };
        };
        let winnerDeclarationsToMigrateArray = List.toArray<Types.ChallengeWinnerDeclaration>(winnerDeclarationsToMigrate);

        let archiveCanisterActor = actor(ARCHIVE_CHALLENGES_CANISTER_ID) : Types.ArchiveChallengesCanister_Actor;

        let input : Types.WinnerDeclarationMigrationInput = {
            winnerDeclarations = winnerDeclarationsToMigrateArray;
        };

        D.print("GameState: migrateWinnerDeclarationsAdmin - migrating winnerDeclarations: "# debug_show(winnerDeclarationsToMigrateArray.size()));
        let migrateResult : Types.WinnerDeclarationMigrationResult = await archiveCanisterActor.addWinnerDeclarations(input);
        D.print("GameState: migrateWinnerDeclarationsAdmin - migrateResult: "# debug_show(migrateResult));
        switch (migrateResult) {
            case (#Ok(migrated)) {
                D.print("GameState: migrateWinnerDeclarationsAdmin - migrated: "# debug_show(migrated));
                // Remove the migrated winner declarations
                for (challengeId in challengeIdsToMigrate.vals()) {
                    ignore winnerDeclarationForChallenge.remove(challengeId);
                };
            };
            case (#Err(migrationError)) {
                D.print("GameState: migrateWinnerDeclarationsAdmin - migrationError: "# debug_show(migrationError));
                return #Err(#Other("Error during winner declarations migration: " # debug_show(migrationError)));
            };
            case (_) {
                return #Err(#FailedOperation);
            }
        };

        let finalWinnerDeclarationsSize : Nat = winnerDeclarationForChallenge.size();
        let authRecord = { auth = "Winner declarations migrated. initialWinnerDeclarationsSize: " # debug_show(initialWinnerDeclarationsSize) # "; finalWinnerDeclarationsSize: " # debug_show(finalWinnerDeclarationsSize) };
        return #Ok(authRecord);
    };

    // Scored responses mapped to challenge id
    var scoredResponsesPerChallengeStable : [(Text, List.List<Types.ScoredResponse>)] = [];
    transient var scoredResponsesPerChallenge : HashMap.HashMap<Text, List.List<Types.ScoredResponse>> = HashMap.HashMap(0, Text.equal, Text.hash);
  
    private func putScoredResponseForChallenge(scoredResponseEntry : Types.ScoredResponse) : Nat {
        let currentScoredResponses : List.List<Types.ScoredResponse> = getScoredResponsesForChallenge(scoredResponseEntry.challengeId);
        let updatedScoredResponses = List.push<Types.ScoredResponse>(scoredResponseEntry, currentScoredResponses);
        scoredResponsesPerChallenge.put(scoredResponseEntry.challengeId, updatedScoredResponses);
        // return number of scored responses for this challenge
        return List.size<Types.ScoredResponse>(updatedScoredResponses);
    };

    private func getScoredResponse(challengeId : Text, submissionId : Text) : ?Types.ScoredResponse {
        let currentScoredResponses : List.List<Types.ScoredResponse> = getScoredResponsesForChallenge(challengeId);
        return List.find(currentScoredResponses, func(scoredResponseEntry: Types.ScoredResponse) : Bool { scoredResponseEntry.submissionId == submissionId });
    };

    private func getScoredResponsesForChallenge(challengeId : Text) : List.List<Types.ScoredResponse> {
        let scoredResponsesForChallenge : ?List.List<Types.ScoredResponse> = scoredResponsesPerChallenge.get(challengeId);
        switch (scoredResponsesForChallenge) {
            case (null) { return List.nil<Types.ScoredResponse>(); };
            case (?scoredResponsesForChallenge) { return scoredResponsesForChallenge; };
        };
    };

    private func deleteScoredResponsesForChallenge(challengeId : Text, submissionId : Text) : Text {
        let currentScoredResponses : List.List<Types.ScoredResponse> = getScoredResponsesForChallenge(challengeId);
        let updatedScoredResponses = List.filter(currentScoredResponses, func(scoredResponseEntry: Types.ScoredResponse) : Bool { scoredResponseEntry.submissionId != submissionId });
        scoredResponsesPerChallenge.put(challengeId, updatedScoredResponses);
        return challengeId;
    };

    // Admin functions to get all scored responses
    public shared query (msg) func getScoredChallengesAdmin() : async Types.ScoredChallengesResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        let scoredChallengesArray : [(Text, List.List<Types.ScoredResponse>)] = Iter.toArray(scoredResponsesPerChallenge.entries());

        return #Ok(scoredChallengesArray);
    };

    public shared query (msg) func getNumScoredChallengesAdmin() : async Types.NatResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        let scoredChallengesArray : [(Text, List.List<Types.ScoredResponse>)] = Iter.toArray(scoredResponsesPerChallenge.entries());

        return #Ok(scoredChallengesArray.size());
    };

    public shared (msg) func migrateScoredResponsesForChallengeAdmin(challengeIdToMigrate : Text) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let initialScoredResponsesPerChallengeSize : Nat = scoredResponsesPerChallenge.size();
        // Get scored responses for the challenge id
        var scoredResponsesToMigrate : [Types.ScoredResponse] = [];
        switch (scoredResponsesPerChallenge.get(challengeIdToMigrate)) {
            case (null) { return #Err(#InvalidId); };
            case (?scoredResponsesForChallenge) { scoredResponsesToMigrate := List.toArray<Types.ScoredResponse>(scoredResponsesForChallenge); };
        };
        let archiveCanisterActor = actor(ARCHIVE_CHALLENGES_CANISTER_ID) : Types.ArchiveChallengesCanister_Actor;

        let input : Types.ScoredResponsesForChallengeMigrationInput = {
            scoredResponses = scoredResponsesToMigrate;
        };

        D.print("GameState: migrateScoredResponsesForChallenge - migrating scoredResponses: "# debug_show(scoredResponsesToMigrate.size()));
        let migrateResult : Types.ScoredResponsesMigrationResult = await archiveCanisterActor.addScoredResponsesForChallenge(input);
        D.print("GameState: migrateScoredResponsesForChallenge - migrateResult: "# debug_show(migrateResult));
        switch (migrateResult) {
            case (#Ok(migrated)) {
                D.print("GameState: migrateScoredResponsesForChallenge - migrated: "# debug_show(migrated));
                // Remove the migrated scored responses
                ignore scoredResponsesPerChallenge.remove(challengeIdToMigrate);
            };
            case (#Err(migrationError)) {
                D.print("GameState: migrateScoredResponsesForChallenge - migrationError: "# debug_show(migrationError));
                return #Err(#Other("Error during scored responses migration: " # debug_show(migrationError)));
            };
            case (_) {
                return #Err(#FailedOperation);
            }
        };

        let finalScoredResponsesPerChallengeSize : Nat = scoredResponsesPerChallenge.size();
        let authRecord = { auth = "Scored responses for challenge migrated. initialScoredResponsesPerChallengeSize: " # debug_show(initialScoredResponsesPerChallengeSize) # "; finalScoredResponsesPerChallengeSize: " # debug_show(finalScoredResponsesPerChallengeSize) };
        return #Ok(authRecord);
    };

    // mAIning rewards
        // TODO - Design: define details of sponsored challenges and then add reward per challenge
    transient let DEFAULT_REWARD_PER_CHALLENGE : Types.RewardPerChallenge = {
        rewardType : Types.RewardType = #MainerToken;
        totalAmount : Nat = 18190327330;
        winnerAmount : Nat = 6366614570; // 35% of totalAmount
        secondPlaceAmount : Nat = 2728549100; // 15% of totalAmount
        thirdPlaceAmount : Nat = 909516367; // 5% of totalAmount
        amountForAllParticipants : Nat = 8185647290; // 45% of totalAmount
    };

    var rewardPerChallenge : Types.RewardPerChallenge = DEFAULT_REWARD_PER_CHALLENGE;

    public shared (msg) func getRewardPerChallengeAdmin() : async Types.RewardPerChallengeResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(rewardPerChallenge);
    };

    public shared (msg) func setRewardPerChallengeAdmin(totalReward : Nat) : async Types.RewardPerChallengeResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let newRewards : Types.RewardPerChallenge = {
            rewardType : Types.RewardType = #MainerToken;
            totalAmount : Nat = totalReward;
            winnerAmount : Nat = totalReward * 35 / 100;
            secondPlaceAmount : Nat = totalReward * 15 / 100;
            thirdPlaceAmount : Nat = totalReward * 5 / 100;
            amountForAllParticipants : Nat = totalReward * 45 / 100;
        };
        rewardPerChallenge := newRewards;
        return #Ok(rewardPerChallenge);
    };

    private func getRewardAmountForResult(achievedResult : Types.ChallengeParticipationResult, totalNumberParticipants : Nat) : Nat {
        let participationReward = rewardPerChallenge.amountForAllParticipants / totalNumberParticipants; 
        switch (achievedResult) {
            case (#Winner) { return rewardPerChallenge.winnerAmount + participationReward; };
            case (#SecondPlace) { return rewardPerChallenge.secondPlaceAmount + participationReward; };
            case (#ThirdPlace) { return rewardPerChallenge.thirdPlaceAmount + participationReward; };
            case (#Participated) { return participationReward; };
            case (_) { return 0; };
        };
    };

    private func getRewardForChallengeParticipant(challengeId : Text, achievedResult : Types.ChallengeParticipationResult, totalNumberParticipants : Nat) : Types.ChallengeWinnerReward { 
        var rewardAmount : Nat = getRewardAmountForResult(achievedResult, totalNumberParticipants);
        
        let participantReward : Types.ChallengeWinnerReward = {
            rewardType : Types.RewardType = rewardPerChallenge.rewardType;
            amount : Nat = rewardAmount;
            rewardDetails : Text = "";
            distributed : Bool = false;
            distributedTimestamp : ?Nat64 = null;
        };

        return participantReward;
    };

    private func getParticipantEntryFromScoredResponse(scoredResponse : Types.ScoredResponse, achievedResult : Types.ChallengeParticipationResult, totalNumberParticipants : Nat) : ?Types.ChallengeParticipantEntry {
        switch (getMainerAgentCanister(Principal.toText(scoredResponse.submittedBy))) {
            case (null) { return null; };
            case (?mainerAgentEntry) {
                let participantReward : Types.ChallengeWinnerReward = getRewardForChallengeParticipant(scoredResponse.challengeId, achievedResult, totalNumberParticipants);

                let participantEntry : Types.ChallengeParticipantEntry = {
                    submissionId : Text = scoredResponse.submissionId;
                    submittedBy : Principal = scoredResponse.submittedBy;
                    ownedBy: Principal = mainerAgentEntry.ownedBy;
                    result : Types.ChallengeParticipationResult = achievedResult;
                    reward : Types.ChallengeWinnerReward = participantReward;
                };

                return ?participantEntry;                                            
            };
        };
    };

    private func compareScoredResponses(resA : Types.ScoredResponse, resB : Types.ScoredResponse) : Order.Order {
        // Note: the sort logic is in increasing order, i.e. if we want the highest scoring entries first we need to reverse the logic
        if (resA.score > resB.score) {
            // response A scored higher and should be listed first
            return #less;
        } else if (resA.score == resB.score) {
            // responses A and B scored equally
            return #equal;
        } else {
            // response B scored higher and response AI should be listed after
            return #greater;
        };
    };

    private func rankScoredResponsesForChallenge(challengeId : Text) : ?Types.ChallengeWinnerDeclaration {
        // Get all scored responses for this challenge
        let currentScoredResponses : List.List<Types.ScoredResponse> = getScoredResponsesForChallenge(challengeId);
        let numberOfParticipants : Nat = List.size<Types.ScoredResponse>(currentScoredResponses);
        let currentScoredResponsesIter : Iter.Iter<Types.ScoredResponse> = Iter.fromList(currentScoredResponses);
        // Sort
        let sortedScoredResponsesIter : Iter.Iter<Types.ScoredResponse> = Iter.sort<Types.ScoredResponse>(currentScoredResponsesIter, compareScoredResponses);

        var participantsList : List.List<Types.ChallengeParticipantEntry> = List.nil<Types.ChallengeParticipantEntry>();

        // 1st Place (winner)
        let winnerScoredResponseEntry : ?Types.ScoredResponse = sortedScoredResponsesIter.next();
        switch (winnerScoredResponseEntry) {
            case (null) { return null };
            case (?winnerScoredResponse) {
                let winnerParticipantEntry : ?Types.ChallengeParticipantEntry = getParticipantEntryFromScoredResponse(winnerScoredResponse, #Winner, numberOfParticipants);
                switch (winnerParticipantEntry) {
                    case (null) { return null };
                    case (?winnerParticipant) {
                        // 2nd Place
                        let secondPlaceScoredResponseEntry : ?Types.ScoredResponse = sortedScoredResponsesIter.next();
                        switch (secondPlaceScoredResponseEntry) {
                            case (null) { return null };
                            case (?secondPlaceScoredResponse) {
                                let secondPlaceParticipantEntry : ?Types.ChallengeParticipantEntry = getParticipantEntryFromScoredResponse(secondPlaceScoredResponse, #SecondPlace, numberOfParticipants);
                                switch (secondPlaceParticipantEntry) {
                                    case (null) { return null };
                                    case (?secondPlaceParticipant) {
                                        // 3rd Place
                                        let thirdPlaceScoredResponseEntry : ?Types.ScoredResponse = sortedScoredResponsesIter.next();
                                        switch (thirdPlaceScoredResponseEntry) {
                                            case (null) { return null };
                                            case (?thirdPlaceScoredResponse) {
                                                let thirdPlaceParticipantEntry : ?Types.ChallengeParticipantEntry = getParticipantEntryFromScoredResponse(thirdPlaceScoredResponse, #ThirdPlace, numberOfParticipants);
                                                switch (thirdPlaceParticipantEntry) {
                                                    case (null) { return null };
                                                    case (?thirdPlaceParticipant) {
                                                        // Remaining participants
                                                        for (nextScoredResponse in sortedScoredResponsesIter) {
                                                            var nextParticipantEntry : ?Types.ChallengeParticipantEntry = getParticipantEntryFromScoredResponse(nextScoredResponse, #Participated, numberOfParticipants);
                                                            switch (nextParticipantEntry) {
                                                                case (null) { };
                                                                case (?nextParticipant) { participantsList := List.push<Types.ChallengeParticipantEntry>(nextParticipant, participantsList); };
                                                            };
                                                        };

                                                        let challengeWinnerDeclaration : Types.ChallengeWinnerDeclaration = {
                                                            challengeId : Text = challengeId;
                                                            finalizedTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
                                                            winner : Types.ChallengeParticipantEntry = winnerParticipant;
                                                            secondPlace : Types.ChallengeParticipantEntry = secondPlaceParticipant;
                                                            thirdPlace : Types.ChallengeParticipantEntry = thirdPlaceParticipant;
                                                            participants : List.List<Types.ChallengeParticipantEntry> = participantsList;
                                                        };
                                                        // Store the winner declaration
                                                        let putResult = putWinnerDeclarationForChallenge(challengeId, challengeWinnerDeclaration);

                                                        return ?challengeWinnerDeclaration;
                                                    };
                                                };
                                            };
                                        };
                                    };
                                };
                            };
                        };
                    };
                };
            };
        };

    };    

    // -------------------------------------------------------------------------------
    // Canister Endpoints

    public shared (msg) func setInitialChallengeTopics() : async Types.StatusCodeRecordResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        D.print("GameState: setInitialChallengeTopics - entered");
        // Ensure the CyclesFlows are set for Challenge Generation
        setCyclesFlow();

        // Start with some initial topics
        let initialTopics : [Text] = [
            "crypto",     "nature",      "space", "history", "science", 
            "technology", "engineering", "math",  "art",     "music"
        ];
        for (initialTopic in Iter.fromArray(initialTopics)) {
            let challengeTopicId : Text = await Utils.newRandomUniqueId();

            let challengeTopic : Types.ChallengeTopic = {
                challengeTopic : Text = initialTopic;
                challengeTopicId : Text = challengeTopicId;
                challengeTopicCreationTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
                challengeTopicStatus : Types.ChallengeTopicStatus = #Open;
                cyclesGenerateChallengeGsChctrl : Nat = cyclesGenerateChallengeGsChctrl;
                cyclesGenerateChallengeChctrlChllm : Nat = cyclesGenerateChallengeChctrlChllm;
            };

            D.print("GameState: init - Adding challengeTopic: " # debug_show(challengeTopic));
            let _ = putOpenChallengeTopic(challengeTopicId, challengeTopic);
        };
        return #Ok({ status_code = 200 });
    };
    
    // Function for Admin to add new challengeTopics
    public shared (msg) func addChallengeTopic(challengeTopicInput : Types.ChallengeTopicInput) : async Types.ChallengeTopicResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let challengeTopicId : Text = await Utils.newRandomUniqueId();

        let challengeTopic : Types.ChallengeTopic = {
            challengeTopic : Text = challengeTopicInput.challengeTopic;
            challengeTopicId : Text = challengeTopicId;
            challengeTopicCreationTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
            challengeTopicStatus : Types.ChallengeTopicStatus = #Open;
            cyclesGenerateChallengeGsChctrl : Nat = cyclesGenerateChallengeGsChctrl;
            cyclesGenerateChallengeChctrlChllm : Nat = cyclesGenerateChallengeChctrlChllm;
        };

        let _ = putOpenChallengeTopic(challengeTopicId, challengeTopic);
        return #Ok(challengeTopic);
    };

    // Function for Challenger canister to retrieve current challenges
    public shared query (msg) func getCurrentChallenges() : async Types.ChallengesResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (PAUSE_PROTOCOL) {
            return #Err(#Other("Protocol is currently paused"));
        };
        // Only official Challenger canisters may call this
        switch (getChallengerCanister(Principal.toText(msg.caller))) {
            case (null) { return #Err(#Unauthorized); };
            case (?challengerEntry) {
                let challenges : [Types.Challenge] = getOpenChallenges();
                return #Ok(challenges);                
            };
        };
    };

    // Functions for Admin to retrieve current challenges
    public shared query (msg) func getCurrentChallengesAdmin() : async Types.ChallengesResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let challenges : [Types.Challenge] = getOpenChallenges();
        return #Ok(challenges);
    };

    public shared query (msg) func getNumCurrentChallengesAdmin() : async Types.NatResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let challenges : [Types.Challenge] = getOpenChallenges();
        return #Ok(challenges.size());
    };

    // Functions for Admin to reset (delete all) current (open) challenges
    public shared (msg) func resetCurrentChallengesAdmin() : async Types.StatusCodeRecordResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        D.print("GameState: resetCurrentChallengesAdmin - entered");
        if (not resetOpenChallenges()){
            return #Err(#Other("An error occurred resetting the challenges"));
        };
        return #Ok({ status_code = 200 });
    };

    // Test function for admin to test getRandomOpenChallengeTopic
    public shared (msg) func getRandomOpenChallengeTopicAdmin() : async Types.ChallengeTopicResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let challengeTopicResult : ?Types.ChallengeTopic = await getRoundRobinChallengeTopic(#Open);
        switch (challengeTopicResult) {
            case (?challengeTopic) {
                // Now we can return the challenge topic
                D.print("GameState: getRandomOpenChallengeTopicAdmin - Returning the challenge topic" # debug_show(challengeTopic));
                return #Ok(challengeTopic);
            };
            case (_) { return #Err(#FailedOperation); };
        };             
    };

    // Test function for admin to test getRoundRobinChallenge
    public shared (msg) func getRandomOpenChallengeAdmin() : async Types.ChallengeResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let challengeResult : ?Types.Challenge = await getRoundRobinChallenge(#Open);
        switch (challengeResult) {
            case (?challenge) {
                // Now we can return the challenge
                D.print("GameState: getRandomOpenChallengeAdmin - Returning the challenge" # debug_show(challenge));
                return #Ok(challenge);
            };
            case (_) { return #Err(#FailedOperation); };
        };             
    };

    // Function for Challenger agent canister to retrieve a random challenge topic
    public shared (msg) func getRandomOpenChallengeTopic() : async Types.ChallengeTopicResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (PAUSE_PROTOCOL) {
            return #Err(#Other("Protocol is currently paused"));
        };
        D.print("GameState: getRandomOpenChallengeTopic - entered");
        switch (getChallengerCanister(Principal.toText(msg.caller))) {
            case (null) { return #Err(#Unauthorized); };
            case (?_challengerEntry) {
                // Do we already have enough open challenges?
                let openChallenges : [Types.Challenge] = getOpenChallenges();
                if (openChallenges.size() >= THRESHOLD_MAX_OPEN_CHALLENGES) {
                    return #Err(#Other("We already have sufficient open challenges."));
                };
                D.print("GameState: getRandomOpenChallengeTopic - getting the ChallengeTopic");
                // let challengeTopicResult : ?Types.ChallengeTopic = await getRandomChallengeTopic(#Open);
                let challengeTopicResult : ?Types.ChallengeTopic = await getRoundRobinChallengeTopic(#Open);
                switch (challengeTopicResult) {
                    case (?challengeTopic) {
                        // First send cycles to the Challenger to pay for the challenge generation
                        let cyclesAdded = cyclesGenerateChallengeGsChctrl;
                        D.print("GameState: getRandomOpenChallengeTopic - calling Cycles.add for = " # debug_show(cyclesAdded) # " Cycles");
                        Cycles.add<system>(cyclesAdded);
                        try {
                            let deposit_cycles_args = { canister_id : Principal = msg.caller; };
                            let _ = ignore IC0.deposit_cycles(deposit_cycles_args);

                            D.print("GameState: getRandomOpenChallengeTopic - Successfully send to system via ignore " # debug_show(cyclesAdded) # " cycles to Challenger canister " # Principal.toText(msg.caller) );

                            // Now we can return the challenge topic
                            D.print("GameState: getRandomOpenChallengeTopic - Returning the challenge topic" # debug_show(challengeTopic));
                            return #Ok(challengeTopic);

                        } catch (e) {
                            D.print("GameState: getRandomOpenChallengeTopic - Failed to deposit " # debug_show(cyclesAdded) # " cycles to Challenger canister " # Principal.toText(msg.caller));
                            D.print("GameState: getRandomOpenChallengeTopic - Failed to deposit error is" # Error.message(e));

                            return #Err(#FailedOperation);
                        };    
                    };
                    case (_) { return #Err(#FailedOperation); };
                };             
            };
        };
    };

    // Function for Challenger canister to add new challenge
    public shared (msg) func addChallenge(newChallenge : Types.NewChallengeInput) : async Types.ChallengeAdditionResult {
        D.print("GameState: addChallenge - entered");
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (PAUSE_PROTOCOL) {
            return #Err(#Other("Protocol is currently paused"));
        };

        // TODO - Implementation: require cycles for adding new challenge

        // Only official Challenger canisters may call this
        switch (getChallengerCanister(Principal.toText(msg.caller))) {
            case (null) { 
                D.print("GameState: addChallenge - REJECTED: caller is not an official challenger canister");
                return #Err(#Unauthorized); 
            };
            case (?challengerEntry) {
                D.print("GameState: addChallenge - found challengerEntry");
                // Verify consistency of the caller
                if (challengerEntry.address != Principal.toText(msg.caller)) {
                    D.print("GameState: addChallenge - REJECTED: challenger address mismatch");
                    return #Err(#Unauthorized);
                };

                // For debug purposes, print number of open challenges
                let openChallenges : [Types.Challenge] = getOpenChallenges();
                D.print("GameState: addChallenge - number of open challenges before adding: " # Nat.toText(openChallenges.size()));

                D.print("GameState: addChallenge - generating new challenge ID with incremental counter");
                challengeIdCounter += 1;
                let challengeId : Text = Nat.toText(challengeIdCounter);
                D.print("GameState: addChallenge - generated challengeId: " # debug_show(challengeId));

                let challengeAdded : Types.Challenge = {
                    challengeTopic : Text = newChallenge.challengeTopic;
                    challengeTopicId : Text = newChallenge.challengeTopicId;
                    challengeTopicCreationTimestamp : Nat64 = newChallenge.challengeTopicCreationTimestamp;
                    challengeTopicStatus : Types.ChallengeTopicStatus = newChallenge.challengeTopicStatus;
                    cyclesGenerateChallengeGsChctrl : Nat = newChallenge.cyclesGenerateChallengeGsChctrl;
                    cyclesGenerateChallengeChctrlChllm : Nat = newChallenge.cyclesGenerateChallengeChctrlChllm;
                    challengeId : Text = challengeId;
                    challengeQuestion : Text = newChallenge.challengeQuestion;
                    challengeQuestionSeed : Nat32 = newChallenge.challengeQuestionSeed;
                    mainerPromptId : Text = newChallenge.mainerPromptId;
                    mainerMaxContinueLoopCount : Nat = newChallenge.mainerMaxContinueLoopCount;
                    mainerNumTokens : Nat64 = newChallenge.mainerNumTokens;
                    mainerTemp : Float = newChallenge.mainerTemp;
                    judgePromptId : Text = newChallenge.judgePromptId;
                    challengeCreationTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
                    challengeCreatedBy : Types.CanisterAddress = challengerEntry.address;
                    challengeStatus : Types.ChallengeStatus = #Open;
                    challengeClosedTimestamp : ?Nat64 = null;
                    cyclesSubmitResponse : Nat = cyclesSubmitResponse;
                    protocolOperationFeesCut : Nat = protocolOperationFeesCut;
                    cyclesGenerateResponseSactrlSsctrl : Nat = cyclesGenerateResponseSactrlSsctrl;
                    cyclesGenerateResponseSsctrlGs : Nat = cyclesGenerateResponseSsctrlGs;
                    cyclesGenerateResponseSsctrlSsllm : Nat = cyclesGenerateResponseSsctrlSsllm;
                    cyclesGenerateResponseOwnctrlGs : Nat = cyclesGenerateResponseOwnctrlGs;
                    cyclesGenerateResponseOwnctrlOwnllmLOW : Nat = cyclesGenerateResponseOwnctrlOwnllmLOW;
                    cyclesGenerateResponseOwnctrlOwnllmMEDIUM : Nat = cyclesGenerateResponseOwnctrlOwnllmMEDIUM;
                    cyclesGenerateResponseOwnctrlOwnllmHIGH : Nat = cyclesGenerateResponseOwnctrlOwnllmHIGH;
                };

                D.print("GameState: addChallenge - storing challenge in open challenges storage");
                let putResult = putOpenChallenge(challengeId, challengeAdded);
                // For debug purposes, print number of open challenges
                let openChallengesAfter : [Types.Challenge] = getOpenChallenges();
                D.print("GameState: addChallenge - number of open challenges affter adding: " # Nat.toText(openChallengesAfter.size()));

                ignore increaseTotalProtocolCyclesBurnt(CYCLES_BURNT_CHALLENGE_CREATION);
                D.print("GameState: addChallenge - returning to Challenger");
                return #Ok(challengeAdded);                        
            };             
        };
    };

    // Admin functions to get the official protocol canisters
    public shared (msg) func getOfficialChallengerCanisters() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let challengerCanister : ?Types.OfficialProtocolCanister = getChallengerCanister("br5f7-7uaaa-aaaaa-qaaca-cai");
        switch (challengerCanister) {
            case (null) { return #Err(#InvalidId); };
            case (?canisterEntry) { return #Ok({ auth = canisterEntry.address }); };
        }; 
    };

    public shared (msg) func getSharedServiceCanistersAdmin() : async Types.OfficialProtocolCanistersResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let sharedServiceCanisters : [Types.OfficialProtocolCanister] = Iter.toArray(sharedServiceCanistersStorage.vals());
        return #Ok(sharedServiceCanisters);
    };

    public shared (msg) func removeSharedServiceCanisterAdmin( {canisterId : Text} ) : async Types.StatusCodeRecordResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        switch (removeSharedServiceCanister(canisterId)) {
            case (false) { return #Err(#Other("ShareService Canister ID not found: " # canisterId)); };
            case (true) { return #Ok({ status_code = 200 }); };
        };
    };

    // Admin function to add an official protocol canister
    public shared (msg) func addOfficialCanister(canisterEntryToAdd : Types.CanisterInput) : async Types.StatusCodeRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        switch (canisterEntryToAdd.canisterType) {
            case (#Challenger) {
                let canisterEntry : Types.OfficialProtocolCanister = {
                    address : Text = canisterEntryToAdd.address;
                    subnet : Text = canisterEntryToAdd.subnet;
                    canisterType: Types.ProtocolCanisterType = canisterEntryToAdd.canisterType;
                    creationTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
                    createdBy : Principal = msg.caller;
                    ownedBy : Principal = Principal.fromActor(this);
                    status : Types.CanisterStatus = #Running;
                };
                let putResponse = putChallengerCanister(canisterEntryToAdd.address, canisterEntry);
                if (not putResponse) {
                    return #Err(#Other("An error adding the canister occurred"));
                };
            };
            case (#Judge) {
                let canisterEntry : Types.OfficialProtocolCanister = {
                    address : Text = canisterEntryToAdd.address;
                    subnet : Text = canisterEntryToAdd.subnet;
                    canisterType: Types.ProtocolCanisterType = canisterEntryToAdd.canisterType;
                    creationTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
                    createdBy : Principal = msg.caller;
                    ownedBy : Principal = Principal.fromActor(this);
                    status : Types.CanisterStatus = #Running;
                };
                let putResponse = putJudgeCanister(canisterEntryToAdd.address, canisterEntry);
                if (not putResponse) {
                    return #Err(#Other("An error adding the canister occurred"));
                };
            };
            case (#MainerCreator) {
                let canisterEntry : Types.OfficialProtocolCanister = {
                    address : Text = canisterEntryToAdd.address;
                    subnet : Text = canisterEntryToAdd.subnet;
                    canisterType: Types.ProtocolCanisterType = canisterEntryToAdd.canisterType;
                    creationTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
                    createdBy : Principal = msg.caller;
                    ownedBy : Principal = Principal.fromActor(this);
                    status : Types.CanisterStatus = #Running;
                };
                let putResponse = putMainerCreatorCanister(canisterEntryToAdd.address, canisterEntry);
                if (not putResponse) {
                    return #Err(#Other("An error adding the canister occurred"));
                };
            };
            case (#MainerAgent(#ShareService)) {
                let canisterEntry : Types.OfficialProtocolCanister = {
                    address : Text = canisterEntryToAdd.address;
                    subnet : Text = canisterEntryToAdd.subnet;
                    canisterType: Types.ProtocolCanisterType = canisterEntryToAdd.canisterType;
                    creationTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
                    createdBy : Principal = msg.caller;
                    ownedBy : Principal = Principal.fromActor(this);
                    status : Types.CanisterStatus = #Running;
                };
                let putResponse = putSharedServiceCanister(canisterEntryToAdd.address, canisterEntry);
                if (not putResponse) {
                    return #Err(#Other("An error adding the canister occurred"));
                };
            };
            case (_) { return #Err(#Other("Unsupported")); }
        };
        ignore increaseTotalProtocolCyclesBurnt(CYCLES_BURNT_CANISTER_CREATION);
        return #Ok({ status_code = 200 });
    };

    // Function to unlock a mAIner (and thus gain the right to create one and follow the whitelist creation flow below)
        // (called by admin e.g. when lottery is won with user as mAIner owner, potentially later on called by users directly too)
    public shared (msg) func unlockUserMainerAgent(mainerCreationInput : Types.MainerCreationInput) : async Types.MainerAgentCanisterResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized); 
        };
        // Only admins may call this (at least initially)
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        // Sanity checks on configuration of mAIner agent
        let mainerConfig : Types.MainerConfigurationInput = mainerCreationInput.mainerConfig;
        switch (mainerConfig.selectedLLM) {
            case (null) {
                // use default model
            };
            case (?#Qwen2_5_500M) {
                // continue
            };
            case (_) { return #Err(#Other("Unsupported")); }
        };
        switch (mainerConfig.mainerAgentCanisterType) {
            case (#Own) {
                // continue
            };
            case (#ShareAgent) {
                // continue
            };
            case (_) { return #Err(#Other("Unsupported")); }
        };

        // Check that not too many mAIners are being created
        if (isLimitForCreatingMainerReached(mainerConfig.mainerAgentCanisterType)) {
            return #Err(#Other("Limit of mAIners reached"));
        };

        var ownedBy : Principal = msg.caller; // User
        if (Principal.isController(msg.caller)) {
            switch (mainerCreationInput.owner) {
                case (null) {
                    return #Err(#Other("Unsupported"));
                };
                case (?ownerPrincipal) {
                    ownedBy := ownerPrincipal; // User specified by Controller
                };
            };            
        };
        
        let canisterEntry : Types.OfficialMainerAgentCanister = {
            address : Text = ""; // To be assigned (when Controller canister is created)
            subnet : Text = ""; // To be assigned (when Controller canister is created)
            canisterType: Types.ProtocolCanisterType = #MainerAgent(mainerConfig.mainerAgentCanisterType);
            creationTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
            createdBy : Principal = msg.caller; // Controller (e.g. backend) or User
            ownedBy : Principal = ownedBy;
            status : Types.CanisterStatus = #Unlocked;
            mainerConfig : Types.MainerConfigurationInput = mainerConfig;
        };
        switch (putUserMainerAgent(canisterEntry)) {
            case (true) {
                return #Ok(canisterEntry);
            };
            case (false) { return #Err(#FailedOperation); }
        };
    };

    // Helpers for payments
    var redeemedTransactionBlocksStorageStable : [(Nat, Types.RedeemedTransactionBlock)] = [];
    transient var redeemedTransactionBlocksStorage : HashMap.HashMap<Nat, Types.RedeemedTransactionBlock> = HashMap.HashMap(0, Nat.equal, Hash.hash);

    // Ledger blocks of marketplace purchases: they paid for a mAIner, so they can't be redeemed for anything else.
    // checkPayer refuses these blocks too, and it alone covers the purchases from before this storage existed.
    // Kept apart from redeemedTransactionBlocksStorage: a new RedeemedForOptions variant would break the Candid interface.
    var marketplacePaymentBlocks : Trie.Trie<Nat, ()> = Trie.empty();

    private func marketplacePaymentBlockKey(transactionBlock : Nat) : Trie.Key<Nat> {
        { key = transactionBlock; hash = Hash.hash(transactionBlock) };
    };

    private func putMarketplacePaymentBlock(transactionBlock : Nat) {
        marketplacePaymentBlocks := Trie.put(marketplacePaymentBlocks, marketplacePaymentBlockKey(transactionBlock), Nat.equal, ()).0;
    };

    private func checkExistingTransactionBlock(transactionBlock : Nat64) : Bool {
        if (Trie.find(marketplacePaymentBlocks, marketplacePaymentBlockKey(Nat64.toNat(transactionBlock)), Nat.equal) != null) {
            return true;
        };
        switch (redeemedTransactionBlocksStorage.get(Nat64.toNat(transactionBlock))) {
            case (null) {
                return false;
            };
            case (?existingTransactionBlock) {
                return true;
            };
        };
    };

    private func putRedeemedTransactionBlock(transactionEntry : Types.RedeemedTransactionBlock) : Bool {
        switch (checkExistingTransactionBlock(transactionEntry.paymentTransactionBlockId)) {
            case (false) {
                // new entry
                redeemedTransactionBlocksStorage.put(Nat64.toNat(transactionEntry.paymentTransactionBlockId), transactionEntry);
                return true;
            };
            case (true) { 
                //existing entry
                return false;
            }; 
        };
    };

    // Function for Admin to get a RedeemedTransactionBlock in case something went wrong and it can then be retried
    public shared (msg) func getRedeemedTransactionBlockAdmin(paymentTransactionBlockId : Types.PaymentTransactionBlockId) : async Types.RedeemedTransactionBlockResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized); 
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        switch (redeemedTransactionBlocksStorage.get(Nat64.toNat(paymentTransactionBlockId.paymentTransactionBlockId))) {
            case (null) {
                return #Err(#Other("GameState: getRedeemedTransactionBlockAdmin - entry not found"));
            };
            case (?entry) {
                return #Ok(entry);
            };
        };
    };

    // Function for Admin to get all RedeemedTransactionBlocks
    public shared (msg) func getRedeemedTransactionBlocksAdmin() : async Types.RedeemedTransactionBlocksResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized); 
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(Iter.toArray(redeemedTransactionBlocksStorage.vals()));
    };

    // Function for Admin to clear a RedeemedTransactionBlock in case something went wrong and it can then be retried
    public shared (msg) func removeRedeemedTransactionBlockAdmin(paymentTransactionBlockId : Types.PaymentTransactionBlockId) : async Types.TextResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized); 
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        switch (redeemedTransactionBlocksStorage.remove(Nat64.toNat(paymentTransactionBlockId.paymentTransactionBlockId))) {
            case (null) {
                return #Err(#Other("GameState: getRedeemedTransactionBlockAdmin - entry not found"));
            };
            case (?entry) {
                // Remove the entry
                return #Ok("GameState: removeRedeemedTransactionBlock - Removed entry: " # debug_show(entry));
            };
        };
    };

    // Helpers for FUNNAI payments
    var redeemedFunnaiTransactionBlocksStorageStable : [(Nat, Types.RedeemedTransactionBlock)] = [];
    transient var redeemedFunnaiTransactionBlocksStorage : HashMap.HashMap<Nat, Types.RedeemedTransactionBlock> = HashMap.HashMap(0, Nat.equal, Hash.hash);

    private func checkExistingFunnaiTransactionBlock(transactionBlock : Nat64) : Bool {
        switch (redeemedFunnaiTransactionBlocksStorage.get(Nat64.toNat(transactionBlock))) {
            case (null) {
                return false;
            };
            case (?existingTransactionBlock) {
                return true;
            };
        };
    };

    private func putRedeemedFunnaiTransactionBlock(transactionEntry : Types.RedeemedTransactionBlock) : Bool {
        switch (checkExistingFunnaiTransactionBlock(transactionEntry.paymentTransactionBlockId)) {
            case (false) {
                // new entry
                redeemedFunnaiTransactionBlocksStorage.put(Nat64.toNat(transactionEntry.paymentTransactionBlockId), transactionEntry);
                return true;
            };
            case (true) { 
                //existing entry
                return false;
            }; 
        };
    };

    // Function for Admin to get a RedeemedTransactionBlock in case something went wrong and it can then be retried
    public shared (msg) func getRedeemedFunnaiTransactionBlockAdmin(paymentTransactionBlockId : Types.PaymentTransactionBlockId) : async Types.RedeemedTransactionBlockResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized); 
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        switch (redeemedFunnaiTransactionBlocksStorage.get(Nat64.toNat(paymentTransactionBlockId.paymentTransactionBlockId))) {
            case (null) {
                return #Err(#Other("GameState: getRedeemedFunnaiTransactionBlockAdmin - entry not found"));
            };
            case (?entry) {
                return #Ok(entry);
            };
        };
    };

    // Function for Admin to get all RedeemedTransactionBlocks
    public shared (msg) func getRedeemedFunnaiTransactionBlocksAdmin() : async Types.RedeemedTransactionBlocksResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized); 
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(Iter.toArray(redeemedFunnaiTransactionBlocksStorage.vals()));
    };

    // Function for Admin to clear a RedeemedTransactionBlock in case something went wrong and it can then be retried
    public shared (msg) func removeRedeemedFunnaiTransactionBlockAdmin(paymentTransactionBlockId : Types.PaymentTransactionBlockId) : async Types.TextResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized); 
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        switch (redeemedFunnaiTransactionBlocksStorage.remove(Nat64.toNat(paymentTransactionBlockId.paymentTransactionBlockId))) {
            case (null) {
                return #Err(#Other("GameState: removeRedeemedFunnaiTransactionBlockAdmin - entry not found"));
            };
            case (?entry) {
                // Remove the entry
                return #Ok("GameState: removeRedeemedFunnaiTransactionBlockAdmin - Removed entry: " # debug_show(entry));
            };
        };
    };

    // Payment memo to specify in transaction to Protocol
    let MEMO_PAYMENT : Nat64 = 173;

    // First byte of the icrc1_memo blob for top-up payments. Same numeric value
    // as MEMO_PAYMENT, prefixed onto the target canister's principal bytes:
    //   icrc1_memo = [MEMO_PAYMENT_MARKER] ++ Principal.toBlob(target_mainer)
    let MEMO_PAYMENT_MARKER : Nat8 = 0xAD;
    transient let PROTOCOL_PRINCIPAL_BLOB : Blob = Principal.toLedgerAccount(Principal.fromActor(this), null);
    let TEAM_WALLET_ICP_NATIVE_ACCOUNT_IDENTIFIER : Text = "5d9bb4f164022de0933d3b45eaf33f1902e9578a2f330a1301d531c42bebf783";
    let TEAM_WALLET_ADDRESS : Blob = "\5D\9B\B4\F1\64\02\2D\E0\93\3D\3B\45\EA\F3\3F\19\02\E9\57\8A\2F\33\0A\13\01\D5\31\C4\2B\EB\F7\83";
    // Construct subaccount for the canister principal
    private func principalToSubaccount(principal : Principal) : Blob {
        let sub = Buffer.Buffer<Nat8>(32);
        let subaccount_blob = Principal.toBlob(principal);

        sub.add(Nat8.fromNat(subaccount_blob.size()));
        sub.append(Buffer.fromArray<Nat8>(Blob.toArray(subaccount_blob)));
        while (sub.size() < 32) {
            sub.add(0);
        };

        Blob.fromArray(Buffer.toArray(sub));
    };
    transient let PROTOCOL_SUBACCOUNT : Blob = principalToSubaccount(Principal.fromActor(this));
    // e.g. this is for dev stage, verify with: https://dashboard.internetcomputer.org/account/c88ef9865df034927487e4178da1f80a1648ec5a764e4959cba513c372ceb520
    //let PROTOCOL_PRINCIPAL_BLOB : Blob = "\C8\8E\F9\86\5D\F0\34\92\74\87\E4\17\8D\A1\F8\0A\16\48\EC\5A\76\4E\49\59\CB\A5\13\C3\72\CE\B5\20";

    var PROTOCOL_CYCLES_BALANCE_BUFFER : Nat = 400 * Constants.CYCLES_TRILLION;

    // Effective bonus percent exposed to callers and used at top-up time. Returns 0 when the
    // protocol must mint cycles via CMC (balance below buffer); bonus only applies when
    // existing GameState cycles balance is used.
    private func effectiveBonusCyclesTopupInPercent() : Nat {
        if (PROTOCOL_CYCLES_BALANCE_BUFFER > Cycles.balance()) {
            return 0;
        };
        bonusCyclesTopupInPercent
    };

    public shared (msg) func setProtocolCyclesBalanceBuffer(newBufferInTrillionCycles : Nat) : async Types.AuthRecordResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        PROTOCOL_CYCLES_BALANCE_BUFFER := newBufferInTrillionCycles * Constants.CYCLES_TRILLION;
        let authRecord = { auth = "You set the buffer." };
        return #Ok(authRecord);
    };

    public query (msg) func getProtocolCyclesBalanceBuffer() : async Types.NatResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(PROTOCOL_CYCLES_BALANCE_BUFFER);
    };

    var CYCLES_BALANCE_THRESHOLD_FUNNAI_TOPUPS : Nat = 600 * Constants.CYCLES_TRILLION;

    public shared (msg) func setCyclesBalanceThresholdFunnaiTopups(newThresholdInTrillionCycles : Nat) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        CYCLES_BALANCE_THRESHOLD_FUNNAI_TOPUPS := newThresholdInTrillionCycles * Constants.CYCLES_TRILLION;
        let authRecord = { auth = "You set the threshold." };
        return #Ok(authRecord);
    };

    public query (msg) func getCyclesBalanceThresholdFunnaiTopups() : async Types.NatResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(CYCLES_BALANCE_THRESHOLD_FUNNAI_TOPUPS);
    };

    // Whether ICP of a payment left this canister, or its cycles may be on their way to the mAIner
    type PaymentProgress = { var fundsMoved : Bool };

    // Redeem a verified ICP payment once. The block is recorded before any funds move, and that record is taken back
    // only when nothing moved. After a later failure it stays: an admin checks what happened, removes it with
    // removeRedeemedTransactionBlockAdmin, and completes the top-up or lets the player try again.
    private func redeemPayment(
        transactionEntry : Types.RedeemedTransactionBlock,
        handleFunds : (Types.RedeemedTransactionBlock, PaymentProgress) -> async* Types.HandleIncomingFundsResult
    ) : async* Types.HandleIncomingFundsResult {
        if (not putRedeemedTransactionBlock(transactionEntry)) {
            return #Err(#Other("Already redeemd this paymentTransactionBlockId " # debug_show(transactionEntry.paymentTransactionBlockId)));
        };
        let progress : PaymentProgress = { var fundsMoved = false };
        try {
            return await* handleFunds(transactionEntry, progress);
        } catch (e) {
            D.print("GameState: redeemPayment - failed for " # debug_show(transactionEntry) # ": " # Error.message(e));
            return #Err(#Other("The payment could not be handled: " # Error.message(e)));
        } finally {
            if (not progress.fundsMoved) {
                redeemedTransactionBlocksStorage.delete(Nat64.toNat(transactionEntry.paymentTransactionBlockId));
            };
        };
    };

    // Decide on usage of incoming funds (e.g. for mAIner creation or top ups)
    private func handleIncomingFunds(transactionEntry : Types.RedeemedTransactionBlock, progress : PaymentProgress) : async* Types.HandleIncomingFundsResult {
        D.print("GameState: handleIncomingFunds - transactionEntry: "# debug_show(transactionEntry));
        // Calculate cut for Protocol's operational expenses (in ICP)
        D.print("GameState: handleIncomingFunds - protocolOperationFeesCut: "# debug_show(protocolOperationFeesCut));
        D.print("GameState: handleIncomingFunds - protocolOperationFeesCut / 100: "# debug_show(protocolOperationFeesCut / 100));
        var amountToKeep : Nat = transactionEntry.amount * protocolOperationFeesCut / 100;
        let amountForMainer : Nat = transactionEntry.amount - amountToKeep;
        var amountToConvert : Nat = 0;
        D.print("GameState: handleIncomingFunds - amountToKeep: "# debug_show(amountToKeep));
        D.print("GameState: handleIncomingFunds - amountForMainer: "# debug_show(amountForMainer));
        switch (transactionEntry.redeemedFor) {
            case (#MainerCreation(#Own)) {
                D.print("GameState: handleIncomingFunds - #MainerCreation(#Own) PROTOCOL_CYCLES_BALANCE_BUFFER: "# debug_show(PROTOCOL_CYCLES_BALANCE_BUFFER)); 
                D.print("GameState: handleIncomingFunds - #MainerCreation(#Own) Cycles.balance(): "# debug_show(Cycles.balance())); 
                if (PROTOCOL_CYCLES_BALANCE_BUFFER > Cycles.balance()) {
                    // Cycles balance is lower than security threshold, so convert the payment's share for the mAIner to cycles
                    amountToConvert := amountForMainer;
                } else {
                    // No need to convert to cycles as cycle balance is high enough
                    amountToConvert := 0;
                };           
            };
            case (#MainerCreation(#ShareAgent)) {
                D.print("GameState: handleIncomingFunds - #MainerCreation(#ShareAgent) PROTOCOL_CYCLES_BALANCE_BUFFER: "# debug_show(PROTOCOL_CYCLES_BALANCE_BUFFER)); 
                D.print("GameState: handleIncomingFunds - #MainerCreation(#ShareAgent) Cycles.balance(): "# debug_show(Cycles.balance())); 
                if (PROTOCOL_CYCLES_BALANCE_BUFFER > Cycles.balance()) {
                    // Cycles balance is lower than security threshold, so convert the payment's share for the mAIner to cycles
                    amountToConvert := amountForMainer;
                } else {
                    // No need to convert to cycles as cycle balance is high enough
                    amountToConvert := 0;
                };
            };
            case (#MainerTopUp(mainerCanisterAddress)) {
                D.print("GameState: handleIncomingFunds - #MainerTopUp(mainerCanisterAddress): "# debug_show(mainerCanisterAddress));
                D.print("GameState: handleIncomingFunds - #MainerTopUp(mainerCanisterAddress) PROTOCOL_CYCLES_BALANCE_BUFFER: "# debug_show(PROTOCOL_CYCLES_BALANCE_BUFFER)); 
                D.print("GameState: handleIncomingFunds - #MainerTopUp(mainerCanisterAddress) Cycles.balance(): "# debug_show(Cycles.balance())); 
                // Key check: existing cycles balance vs CMC conversion. Bonus cycles apply only
                // when amountToConvert = 0 (balance above buffer) — see applyMainerTopupBonus below.
                if (PROTOCOL_CYCLES_BALANCE_BUFFER > Cycles.balance()) {
                    // Cycles balance is lower than security threshold, so convert the payment's share for the mAIner to cycles
                    amountToConvert := amountForMainer;
                } else {
                    // No need to convert to cycles as cycle balance is high enough
                    amountToConvert := 0;
                };
            };
            case (_) { return #Err(#Other("Unsupported")); }
        };
        D.print("GameState: handleIncomingFunds - amountToKeep: "# debug_show(amountToKeep));

        D.print("GameState: handleIncomingFunds - amountToConvert: "# debug_show(amountToConvert));
        if (amountToConvert > 0) {
            // Convert amountToConvert to cycles via Cycles Minting Canister (mint cycles to itself)
            // Send ICP to Cycles Minting Canister
            D.print("GameState: handleIncomingFunds - subaccount: "# debug_show(PROTOCOL_SUBACCOUNT));
            let cmcAccount : TokenLedger.Account = {
                owner : Principal = Principal.fromActor(CMC_ACTOR);
                subaccount : ?Blob = ?PROTOCOL_SUBACCOUNT; // needs to match canister to credit cycles to in notify_top_up call, thus this canister
            };
            let notifyTopUpMemo : ?Blob = ?"\54\50\55\50\00\00\00\00";
            let transferArg : TokenLedger.TransferArg = {
                to : TokenLedger.Account = cmcAccount;
                fee : ?Nat = null;
                memo : ?Blob = notifyTopUpMemo; // needed for CMC to accept top up
                from_subaccount : ?Blob = null;
                created_at_time : ?Nat64 = null;
                amount : Nat = amountToConvert;
            };
            progress.fundsMoved := true; // also when the answer of the ledger is lost
            let transferResult : TokenLedger.Result = await ICP_LEDGER_ACTOR.icrc1_transfer(transferArg);
            D.print("GameState: handleIncomingFunds - transferResult: "# debug_show(transferResult));
            switch (transferResult) {
                case (#Ok(transactionBlockId)) {
                    D.print("GameState: handleIncomingFunds - transferResult #Ok(transactionBlockId): "# debug_show(transactionBlockId));
                    // Then notify Cycles Minting Canister to credit the corresponding cycles to this canister
                    let notifyTopUpArg : CMC.NotifyTopUpArg = {
                        block_index : CMC.BlockIndex = Nat64.fromNat(transactionBlockId);
                        canister_id : Principal = Principal.fromActor(this); // Game State (Protocol); Note: cycles will be sent to mAIner via direct calls as part of dedicated functions (e.g. for creation or for top ups)
                    };
                    let notifyTopUpResult : CMC.NotifyTopUpResult = await CMC_ACTOR.notify_top_up(notifyTopUpArg);
                    D.print("GameState: handleIncomingFunds - transferResult #Ok(transactionBlockId) notifyTopUpResult: "# debug_show(notifyTopUpResult));
                    switch (notifyTopUpResult) {
                        case (#Ok(cyclesReceived)) {
                            D.print("GameState: handleIncomingFunds - transferResult #Ok(transactionBlockId) notifyTopUpResult cyclesReceived: "# debug_show(cyclesReceived));
                            let cyclesForMainer : Nat = cyclesReceived;
                            let cyclesForProtocol : Nat = 0; // Protocol already took its cut in ICP

                            D.print("GameState: handleIncomingFunds - transferResult #Ok(transactionBlockId) notifyTopUpResult cyclesForMainer: "# debug_show(cyclesForMainer));

                            let response : Types.HandleIncomingFundsRecord = {
                                cyclesForProtocol: Nat = cyclesForProtocol;
                                cyclesForMainer : Nat = cyclesForMainer;
                            };
                            D.print("GameState: handleIncomingFunds - transferResult #Ok(transactionBlockId) notifyTopUpResult response: "# debug_show(response));
                            // Disburse incoming ICP to treasury if applicable
                            try {
                                if (DISBURSE_FUNDS_TO_TREASURY and amountToKeep > 0) {
                                    ignore disburseIncomingFundsToTreasury(amountToKeep);
                                };
                            } catch (error : Error) {
                                D.print("GameState: handleIncomingFunds - disburse error: "# Error.message(error));
                            };
                            return #Ok(response);               
                        };
                        case (#Err(topUpError)) {
                            D.print("GameState: handleIncomingFunds - transferResult notifyTopUpResult #Err(topUpError): "# debug_show(topUpError));
                            return #Err(#Other("Error during CMC notify top up: " # debug_show(topUpError)));
                        };
                        case (_) { return #Err(#FailedOperation); }
                    };              
                };
                case (#Err(transferError)) {
                    progress.fundsMoved := false;
                    D.print("GameState: handleIncomingFunds - transferResult #Err(transferError): "# debug_show(transferError));
                    return #Err(#Other("Error during ICP transfer: " # debug_show(transferError)));
                };
                case (_) { return #Err(#FailedOperation); }
            };
        } else {
            // Calculate the amount of cycles that the mAIner will get based on the payment
            D.print("GameState: handleIncomingFunds - no conversion necessary, calculate mAIner's cycles");
            // Call Cycles Minting Canister for cycles/ICP exchange rate            
            // First, get the ICP amount for the mAIner
            let icpAmount = amountForMainer;
            D.print("GameState: handleIncomingFunds - no conversion necessary, icpAmount: "# debug_show(icpAmount));
            // Query the CMC for the current conversion rate
            let queryResult : CMC.IcpXdrConversionRateResponse = await CMC_ACTOR.get_icp_xdr_conversion_rate();
            D.print("GameState: handleIncomingFunds - no conversion necessary, queryResult: "# debug_show(queryResult));
            progress.fundsMoved := true;
            // Extract the conversion rate
            let xdrPermyriadPerIcp = queryResult.data.xdr_permyriad_per_icp;
            D.print("GameState: handleIncomingFunds - no conversion necessary, xdrPermyriadPerIcp: "# debug_show(xdrPermyriadPerIcp));
            // Constants
            let CYCLES_PER_XDR : Nat = 1 * Constants.CYCLES_TRILLION; // 1 trillion cycles per XDR
            D.print("GameState: handleIncomingFunds - no conversion necessary, CYCLES_PER_XDR: "# debug_show(CYCLES_PER_XDR));
            let E8S_PER_ICP : Nat = 100_000_000; // 10^8 e8s per ICP
            // Calculate cycles
            let cycles : Nat = (icpAmount * Nat64.toNat(xdrPermyriadPerIcp) * CYCLES_PER_XDR) / (10_000 * E8S_PER_ICP); // Where 10_000 is to convert from permyriad (1/10000 of a unit)
            D.print("GameState: handleIncomingFunds - no conversion necessary, cycles: "# debug_show(cycles));

            // Bonus only when existing GameState cycles balance is used (amountToConvert = 0 above).
            let cyclesForMainer : Nat = applyMainerTopupBonus(cycles, transactionEntry.redeemedFor, true);
            let cyclesForProtocol : Nat = 0; // Protocol already took its cut in ICP
            
            D.print("GameState: handleIncomingFunds - no conversion necessary, cyclesForMainer: "# debug_show(cyclesForMainer));

            // Disburse incoming ICP to treasury if applicable
            try {
                if (DISBURSE_FUNDS_TO_TREASURY and amountToKeep > 0) {
                    ignore disburseIncomingFundsToTreasury(amountToKeep);
                };
            } catch (error : Error) {
                D.print("GameState: handleIncomingFunds - no conversion necessary, disburse to treasury error: "# Error.message(error));
            };
            // Disburse incoming ICP to team (instead of CMC as no conversion was needed) if applicable
            try {
                if (DISBURSE_FUNDS_TO_TEAM and amountForMainer > 0) {
                    putFailedTeamPayout(transactionEntry.paymentTransactionBlockId, amountForMainer, "On its way. If this entry stays, check the ledger");
                    ignore disburseIncomingFundsToTeam(amountForMainer, transactionEntry.paymentTransactionBlockId);
                };
            } catch (error : Error) {
                D.print("GameState: handleIncomingFunds - no conversion necessary, disburse to team error: "# Error.message(error));
            };

            let response : Types.HandleIncomingFundsRecord = {
                cyclesForProtocol: Nat = cyclesForProtocol;
                cyclesForMainer : Nat = cyclesForMainer;
            };
            D.print("GameState: handleIncomingFunds - no conversion necessary, response: "# debug_show(response));
            return #Ok(response);  
        };
    };
    
    private func whitelistHandleIncomingFunds(transactionEntry : Types.RedeemedTransactionBlock, progress : PaymentProgress) : async* Types.HandleIncomingFundsResult {
        D.print("GameState: whitelistHandleIncomingFunds - transactionEntry: "# debug_show(transactionEntry));
        // No protocol cut for whitelist funds
        var amountToKeep : Nat = 0;
        let amountForMainer : Nat = transactionEntry.amount - amountToKeep;
        var amountToConvert : Nat = 0;
        D.print("GameState: whitelistHandleIncomingFunds - amountToKeep: "# debug_show(amountToKeep));
        D.print("GameState: whitelistHandleIncomingFunds - amountForMainer: "# debug_show(amountForMainer));
        switch (transactionEntry.redeemedFor) {
            case (#MainerCreation(#Own)) {
                D.print("GameState: whitelistHandleIncomingFunds - #MainerCreation(#Own) PROTOCOL_CYCLES_BALANCE_BUFFER: "# debug_show(PROTOCOL_CYCLES_BALANCE_BUFFER)); 
                D.print("GameState: whitelistHandleIncomingFunds - #MainerCreation(#Own) Cycles.balance(): "# debug_show(Cycles.balance())); 
                if (PROTOCOL_CYCLES_BALANCE_BUFFER > Cycles.balance()) {
                    // Cycles balance is lower than security threshold, so convert the payment's share for the mAIner to cycles
                    amountToConvert := amountForMainer;
                } else {
                    // No need to convert to cycles as cycle balance is high enough
                    amountToConvert := 0;
                };           
            };
            case (#MainerCreation(#ShareAgent)) {
                D.print("GameState: whitelistHandleIncomingFunds - #MainerCreation(#ShareAgent) PROTOCOL_CYCLES_BALANCE_BUFFER: "# debug_show(PROTOCOL_CYCLES_BALANCE_BUFFER)); 
                D.print("GameState: whitelistHandleIncomingFunds - #MainerCreation(#ShareAgent) Cycles.balance(): "# debug_show(Cycles.balance())); 
                if (PROTOCOL_CYCLES_BALANCE_BUFFER > Cycles.balance()) {
                    // Cycles balance is lower than security threshold, so convert the payment's share for the mAIner to cycles
                    amountToConvert := amountForMainer;
                } else {
                    // No need to convert to cycles as cycle balance is high enough
                    amountToConvert := 0;
                };
            };
            case (#MainerTopUp(mainerCanisterAddress)) {
                D.print("GameState: whitelistHandleIncomingFunds - #MainerTopUp(mainerCanisterAddress): "# debug_show(mainerCanisterAddress));
                D.print("GameState: whitelistHandleIncomingFunds - #MainerTopUp(mainerCanisterAddress) PROTOCOL_CYCLES_BALANCE_BUFFER: "# debug_show(PROTOCOL_CYCLES_BALANCE_BUFFER));
                D.print("GameState: whitelistHandleIncomingFunds - #MainerTopUp(mainerCanisterAddress) Cycles.balance(): "# debug_show(Cycles.balance()));
                if (PROTOCOL_CYCLES_BALANCE_BUFFER > Cycles.balance()) {
                    amountToConvert := amountForMainer;
                } else {
                    amountToConvert := 0;
                };
            };
            case (_) { return #Err(#Other("Unsupported")); }
        };
        D.print("GameState: whitelistHandleIncomingFunds - amountToConvert: "# debug_show(amountToConvert));
        if (amountToConvert > 0) {
            // Convert amountToConvert to cycles via Cycles Minting Canister (mint cycles to itself)
            // Send ICP to Cycles Minting Canister
            D.print("GameState: whitelistHandleIncomingFunds - subaccount: "# debug_show(PROTOCOL_SUBACCOUNT));
            let cmcAccount : TokenLedger.Account = {
                owner : Principal = Principal.fromActor(CMC_ACTOR);
                subaccount : ?Blob = ?PROTOCOL_SUBACCOUNT; // needs to match canister to credit cycles to in notify_top_up call, thus this canister
            };
            let notifyTopUpMemo : ?Blob = ?"\54\50\55\50\00\00\00\00";
            let transferArg : TokenLedger.TransferArg = {
                to : TokenLedger.Account = cmcAccount;
                fee : ?Nat = null;
                memo : ?Blob = notifyTopUpMemo; // needed for CMC to accept top up
                from_subaccount : ?Blob = null;
                created_at_time : ?Nat64 = null;
                amount : Nat = amountToConvert;
            };
            progress.fundsMoved := true; // also when the answer of the ledger is lost
            let transferResult : TokenLedger.Result = await ICP_LEDGER_ACTOR.icrc1_transfer(transferArg);
            D.print("GameState: whitelistHandleIncomingFunds - transferResult: "# debug_show(transferResult));
            switch (transferResult) {
                case (#Ok(transactionBlockId)) {
                    D.print("GameState: whitelistHandleIncomingFunds - transferResult #Ok(transactionBlockId): "# debug_show(transactionBlockId));
                    // Then notify Cycles Minting Canister to credit the corresponding cycles to this canister
                    let notifyTopUpArg : CMC.NotifyTopUpArg = {
                        block_index : CMC.BlockIndex = Nat64.fromNat(transactionBlockId);
                        canister_id : Principal = Principal.fromActor(this); // Game State (Protocol); Note: cycles will be sent to mAIner via direct calls as part of dedicated functions (e.g. for creation or for top ups)
                    };
                    let notifyTopUpResult : CMC.NotifyTopUpResult = await CMC_ACTOR.notify_top_up(notifyTopUpArg);
                    D.print("GameState: whitelistHandleIncomingFunds - transferResult #Ok(transactionBlockId) notifyTopUpResult: "# debug_show(notifyTopUpResult));
                    switch (notifyTopUpResult) {
                        case (#Ok(cyclesReceived)) {
                            D.print("GameState: whitelistHandleIncomingFunds - transferResult #Ok(transactionBlockId) notifyTopUpResult cyclesReceived: "# debug_show(cyclesReceived));
                            let cyclesForMainer : Nat = cyclesReceived;
                            let cyclesForProtocol : Nat = 0; // Protocol already took its cut in ICP

                            D.print("GameState: whitelistHandleIncomingFunds - transferResult #Ok(transactionBlockId) notifyTopUpResult cyclesForMainer: "# debug_show(cyclesForMainer));

                            let response : Types.HandleIncomingFundsRecord = {
                                cyclesForProtocol: Nat = cyclesForProtocol;
                                cyclesForMainer : Nat = cyclesForMainer;
                            };
                            D.print("GameState: whitelistHandleIncomingFunds - transferResult #Ok(transactionBlockId) notifyTopUpResult response: "# debug_show(response));
                            return #Ok(response);               
                        };
                        case (#Err(topUpError)) {
                            D.print("GameState: whitelistHandleIncomingFunds - transferResult notifyTopUpResult #Err(topUpError): "# debug_show(topUpError));
                            return #Err(#Other("Error during CMC notify top up: " # debug_show(topUpError)));
                        };
                        case (_) { return #Err(#FailedOperation); }
                    };              
                };
                case (#Err(transferError)) {
                    progress.fundsMoved := false;
                    D.print("GameState: whitelistHandleIncomingFunds - transferResult #Err(transferError): "# debug_show(transferError));
                    return #Err(#Other("Error during ICP transfer: " # debug_show(transferError)));
                };
                case (_) { return #Err(#FailedOperation); }
            };
        } else {
            // Calculate the amount of cycles that the mAIner will get based on the payment
            D.print("GameState: whitelistHandleIncomingFunds - no conversion necessary, calculate mAIner's cycles");
            // Call Cycles Minting Canister for cycles/ICP exchange rate            
            // First, get the ICP amount for the mAIner
            let icpAmount = amountForMainer;
            D.print("GameState: whitelistHandleIncomingFunds - no conversion necessary, icpAmount: "# debug_show(icpAmount));
            // Query the CMC for the current conversion rate
            let queryResult : CMC.IcpXdrConversionRateResponse = await CMC_ACTOR.get_icp_xdr_conversion_rate();
            D.print("GameState: whitelistHandleIncomingFunds - no conversion necessary, queryResult: "# debug_show(queryResult));
            progress.fundsMoved := true;
            // Extract the conversion rate
            let xdrPermyriadPerIcp = queryResult.data.xdr_permyriad_per_icp;
            D.print("GameState: whitelistHandleIncomingFunds - no conversion necessary, xdrPermyriadPerIcp: "# debug_show(xdrPermyriadPerIcp));
            // Constants
            let CYCLES_PER_XDR : Nat = 1 * Constants.CYCLES_TRILLION; // 1 trillion cycles per XDR
            D.print("GameState: whitelistHandleIncomingFunds - no conversion necessary, CYCLES_PER_XDR: "# debug_show(CYCLES_PER_XDR));
            let E8S_PER_ICP : Nat = 100_000_000; // 10^8 e8s per ICP
            // Calculate cycles
            let cycles : Nat = (icpAmount * Nat64.toNat(xdrPermyriadPerIcp) * CYCLES_PER_XDR) / (10_000 * E8S_PER_ICP); // Where 10_000 is to convert from permyriad (1/10000 of a unit)
            D.print("GameState: whitelistHandleIncomingFunds - no conversion necessary, cycles: "# debug_show(cycles));
            
            let cyclesForMainer : Nat = applyMainerTopupBonus(cycles, transactionEntry.redeemedFor, true);
            let cyclesForProtocol : Nat = 0; // Protocol already took its cut in ICP
            
            D.print("GameState: whitelistHandleIncomingFunds - no conversion necessary, cyclesForMainer: "# debug_show(cyclesForMainer));
            let response : Types.HandleIncomingFundsRecord = {
                cyclesForProtocol: Nat = cyclesForProtocol;
                cyclesForMainer : Nat = cyclesForMainer;
            };
            D.print("GameState: whitelistHandleIncomingFunds - no conversion necessary, response: "# debug_show(response));
            return #Ok(response);  
        };
    };

    private func handleIncomingFunnai(transactionEntry : Types.RedeemedTransactionBlock) : Types.HandleIncomingFundsResult {
        D.print("GameState: handleIncomingFunnai - transactionEntry: "# debug_show(transactionEntry));
        // Calculate cut for Protocol's operational expenses (in FUNNAI)
        D.print("GameState: handleIncomingFunnai - protocolOperationFeesCut: "# debug_show(protocolOperationFeesCut));
        D.print("GameState: handleIncomingFunnai - protocolOperationFeesCut / 100: "# debug_show(protocolOperationFeesCut / 100));
        var amountToKeep : Nat = transactionEntry.amount * protocolOperationFeesCut / 100;
        let amountForMainer : Nat = transactionEntry.amount - amountToKeep;
        var amountToConvert : Nat = 0;
        D.print("GameState: handleIncomingFunnai - amountToKeep: "# debug_show(amountToKeep));
        D.print("GameState: handleIncomingFunnai - amountForMainer: "# debug_show(amountForMainer));
        switch (transactionEntry.redeemedFor) {
            case (#MainerTopUp(mainerCanisterAddress)) {
                D.print("GameState: handleIncomingFunnai - #MainerTopUp(mainerCanisterAddress): "# debug_show(mainerCanisterAddress)); 
                amountToConvert := 0; // FUNNAI cannot be converted to cycles so will always come from the Game State's cycles balance
            };
            case (_) { return #Err(#Other("Unsupported")); }
        };
        D.print("GameState: handleIncomingFunnai - amountToKeep: "# debug_show(amountToKeep));
        D.print("GameState: handleIncomingFunnai - amountToConvert: "# debug_show(amountToConvert));
        if (amountToConvert > 0) {
            // This should never happen, as FUNNAI cannot be converted to cycles
            return #Err(#FailedOperation);
        } else {
            // Calculate the amount of cycles that the mAIner will get based on the payment
            D.print("GameState: handleIncomingFunnai - no conversion necessary, calculate mAIner's cycles for amountForMainer: " # debug_show(amountForMainer));
            // Get the conversion rate of FUNNAI to cycles as set by the Game State
            var cyclesPerFunnai : Nat = FUNNAI_CYCLES_PRICE;
            // Calculate cycles
            let E8S_PER_ICP : Nat = 100_000_000; // 10^8 e8s per FUNNAI
            var cycles : Nat = amountForMainer * cyclesPerFunnai / E8S_PER_ICP;
            D.print("GameState: handleIncomingFunnai - cycles: "# debug_show(cycles));
            if (cycles > MAX_FUNNAI_TOPUP_CYCLES_AMOUNT) {
                D.print("GameState: handleIncomingFunnai - cycles are bigger than max allowed amount: "# debug_show(MAX_FUNNAI_TOPUP_CYCLES_AMOUNT));
                cycles := MAX_FUNNAI_TOPUP_CYCLES_AMOUNT;
            };
            
            let cyclesForMainer : Nat = cycles;
            let cyclesForProtocol : Nat = 0; // Protocol already took its cut
            
            D.print("GameState: handleIncomingFunnai - cyclesForMainer: "# debug_show(cyclesForMainer));
            let response : Types.HandleIncomingFundsRecord = {
                cyclesForProtocol : Nat = cyclesForProtocol;
                cyclesForMainer : Nat = cyclesForMainer;
            };
            D.print("GameState: handleIncomingFunnai - response: "# debug_show(response));
            return #Ok(response);  
        };
    };

    // A payment counts only for the account that sent it, and only when that account sent it itself
    // (no spender). Returns the reason to refuse it. The verify functions throw it: an #Err lets a controller
    // create a mAIner without the payment, and marks the block as redeemed.
    private func checkPayer(paidFrom : Blob, isPulledBySpender : Bool, payer : ?Principal) : ?Text {
        if (isPulledBySpender) {
            return ?"Payment must be sent by the payer with icrc1_transfer or transfer, not pulled with icrc2_transfer_from";
        };
        switch (payer) {
            case (?principal) {
                if (Blob.notEqual(paidFrom, Principal.toLedgerAccount(principal, null))) {
                    return ?"Payment was not sent from the main account of the payer";
                };
            };
            case (null) {};
        };
        return null;
    };

    // Verify an incoming payment to the Protocol (e.g. for mAIner creation or top ups)
    // payer: the principal whose main account must have paid. With null anyone may have paid a top-up,
    // and the memo must name the target mAIner.
    private func verifyIncomingPayment(
        transactionEntry : Types.RedeemedTransactionBlock,
        payer : ?Principal
    ) : async Types.VerifyPaymentResult {
        // Retrieve transaction from Ledger
            // https://dashboard.internetcomputer.org/canister/ryjl3-tyaaa-aaaaa-aaaba-cai
        let getBlocksArgs : TokenLedger.GetBlocksArgs = {
            start : Nat64 = transactionEntry.paymentTransactionBlockId;
            length : Nat64 = 1;
        };
        D.print("GameState: verifyIncomingPayment - getBlocksArgs: "# debug_show(getBlocksArgs));
        let queryBlocksResponse : TokenLedger.QueryBlocksResponse = try {
            await ICP_LEDGER_ACTOR.query_blocks(getBlocksArgs);
        } catch (e) {
            throw Error.reject("Couldn't read the payment from the ledger: " # Error.message(e));
        };
        D.print("GameState: verifyIncomingPayment - queryBlocksResponse.blocks: "# debug_show(queryBlocksResponse.blocks));
        // Verify transaction exists
        if (queryBlocksResponse.blocks.size() < 1) {
            return #Err(#InvalidId);
        };
        D.print("GameState: verifyIncomingPayment - queryBlocksResponse.blocks.size(): "# debug_show(queryBlocksResponse.blocks.size()));
        let retrievedTransaction : TokenLedger.CandidTransaction = queryBlocksResponse.blocks[0].transaction;
        D.print("GameState: verifyIncomingPayment - retrievedTransaction: "# debug_show(retrievedTransaction));
        // Verify transaction memo
        D.print("GameState: verifyIncomingPayment - retrievedTransaction.memo: "# debug_show(retrievedTransaction.memo));
        D.print("GameState: verifyIncomingPayment - MEMO_PAYMENT: "# debug_show(MEMO_PAYMENT));
        /* if (Nat64.notEqual(retrievedTransaction.memo, MEMO_PAYMENT)) {
            return #Err(#Other("Unsupported Memo"));
        }; */
        // Verify transaction went to Protocol's account
        D.print("GameState: verifyIncomingPayment - retrievedTransaction.operation: "# debug_show(retrievedTransaction.operation));
        switch (retrievedTransaction.operation) {
            case (null) {
                D.print("GameState: verifyIncomingPayment - retrievedTransaction.operation: null");
                return #Err(#Other("Couldn't verify transaction operation details"));  
            };
            case (?transactionOperation) {
                D.print("GameState: verifyIncomingPayment - transactionOperation: "# debug_show(transactionOperation));
                switch (transactionOperation) {
                    case (#Transfer(transferDetails)) {
                        D.print("GameState: verifyIncomingPayment - #Transfer transferDetails: "# debug_show(transferDetails));
                        D.print("GameState: verifyIncomingPayment - transferDetails.to: "# debug_show(transferDetails.to));
                        D.print("GameState: verifyIncomingPayment - PROTOCOL_PRINCIPAL_BLOB: "# debug_show(PROTOCOL_PRINCIPAL_BLOB));
                        D.print("GameState: verifyIncomingPayment - toLedgerAccount: "# debug_show(Principal.toLedgerAccount(Principal.fromActor(this), null)));
                        if (Blob.notEqual(transferDetails.to, PROTOCOL_PRINCIPAL_BLOB)) {
                            return #Err(#Other("Transaction didn't go to Protocol's address")); 
                        };
                        switch (checkPayer(transferDetails.from, transferDetails.spender != null, payer)) {
                            case (?reason) { throw Error.reject(reason); };
                            case (null) {};
                        };
                        // Ensure that paid amount equals price
                        D.print("GameState: verifyIncomingPayment - transactionEntry.redeemedFor: "# debug_show(transactionEntry.redeemedFor));
                        switch (transactionEntry.redeemedFor) {
                            case (#MainerCreation(mainerAgentCanisterType)) {
                                D.print("GameState: verifyIncomingPayment - #MainerCreation mainerAgentCanisterType: "# debug_show(mainerAgentCanisterType));
                                let E8S_PER_ICP_WITH_BUFFER : Nat64 = 90_000_000; // 10^8 e8s per ICP
                                switch (mainerAgentCanisterType) {
                                    case (#Own) {
                                        D.print("GameState: verifyIncomingPayment - #MainerCreation Own transferDetails.amount.e8s: "# debug_show(transferDetails.amount.e8s));
                                        D.print("GameState: verifyIncomingPayment - #MainerCreation Own PRICE_OWN_MAINER: "# debug_show(PRICE_FOR_OWN_MAINER_ICP));
                                        if (transferDetails.amount.e8s < PRICE_FOR_OWN_MAINER_ICP * E8S_PER_ICP_WITH_BUFFER) {
                                            return #Err(#Other("Transaction didn't pay full price"));
                                        };                              
                                    };
                                    case (#ShareAgent) {
                                        D.print("GameState: verifyIncomingPayment - #MainerCreation ShareAgent transferDetails.amount.e8s: "# debug_show(transferDetails.amount.e8s));
                                        D.print("GameState: verifyIncomingPayment - #MainerCreation ShareAgent PRICE_SHARED_MAINER: "# debug_show(PRICE_FOR_SHARE_AGENT_ICP));
                                        if (transferDetails.amount.e8s < PRICE_FOR_SHARE_AGENT_ICP * E8S_PER_ICP_WITH_BUFFER) {
                                            return #Err(#Other("Transaction didn't pay full price"));
                                        };                                
                                    };
                                    case (_) { return #Err(#Other("Unsupported")); }
                                };                             
                            };
                            case (#MainerTopUp(targetAddress)) {
                                D.print("GameState: verifyIncomingPayment - #MainerTopUp targetAddress: " # targetAddress);
                                if (payer == null) {
                                    let blockIdText = Nat64.toText(transactionEntry.paymentTransactionBlockId);
                                    let memoBlob = switch (retrievedTransaction.icrc1_memo) {
                                        case (?b) { b };
                                        case (null) {
                                            return #Err(#Other("Memo of payment block " # blockIdText # " is missing or invalid for target mAIner " # targetAddress));
                                        };
                                    };
                                    let memoBytes = Blob.toArray(memoBlob);
                                    if (memoBytes.size() < 2 or memoBytes[0] != MEMO_PAYMENT_MARKER) {
                                        return #Err(#Other("Memo of payment block " # blockIdText # " is missing or invalid for target mAIner " # targetAddress));
                                    };
                                    let memoTargetBytes = Array.subArray<Nat8>(memoBytes, 1, memoBytes.size() - 1 : Nat);
                                    let memoTarget = Principal.fromBlob(Blob.fromArray(memoTargetBytes));
                                    let expectedTarget = Principal.fromText(targetAddress);
                                    if (not Principal.equal(memoTarget, expectedTarget)) {
                                        return #Err(#Other("Memo of payment block " # blockIdText # " doesn't bind to target mAIner " # targetAddress));
                                    };
                                };
                            };
                            case (_) { return #Err(#Other("Unsupported")); }
                        };
                        D.print("GameState: verifyIncomingPayment - verified: ");
                        let amountPaid = Nat64.toNat(transferDetails.amount.e8s);
                        D.print("GameState: verifyIncomingPayment - amountPaid: "# debug_show(amountPaid));
                        return #Ok({
                            amountPaid : Nat = amountPaid;
                            verified : Bool = true;
                        });
                    };
                    case (_) { return #Err(#Other("Transaction wasn't sent correctly")); }
                };
            };
        };
    };

    // Verify an incoming payment to the Protocol for whitelist actions (e.g. for mAIner creation or top ups)
    private func whitelistVerifyIncomingPayment(transactionEntry : Types.RedeemedTransactionBlock) : async Types.VerifyPaymentResult {
        // Memo to add to transaction?
        // Retrieve transaction from Ledger
            // https://dashboard.internetcomputer.org/canister/ryjl3-tyaaa-aaaaa-aaaba-cai
        let getBlocksArgs : TokenLedger.GetBlocksArgs = {
            start : Nat64 = transactionEntry.paymentTransactionBlockId;
            length : Nat64 = 1;
        };
        D.print("GameState: whitelistVerifyIncomingPayment - getBlocksArgs: "# debug_show(getBlocksArgs));
        let queryBlocksResponse : TokenLedger.QueryBlocksResponse = try {
            await ICP_LEDGER_ACTOR.query_blocks(getBlocksArgs);
        } catch (e) {
            throw Error.reject("Couldn't read the payment from the ledger: " # Error.message(e));
        };
        D.print("GameState: whitelistVerifyIncomingPayment - queryBlocksResponse.blocks: "# debug_show(queryBlocksResponse.blocks));
        // Verify transaction exists
        if (queryBlocksResponse.blocks.size() < 1) {
            return #Err(#InvalidId);
        };
        D.print("GameState: whitelistVerifyIncomingPayment - queryBlocksResponse.blocks.size(): "# debug_show(queryBlocksResponse.blocks.size()));
        let retrievedTransaction : TokenLedger.CandidTransaction = queryBlocksResponse.blocks[0].transaction;
        D.print("GameState: whitelistVerifyIncomingPayment - retrievedTransaction: "# debug_show(retrievedTransaction));
        // Verify transaction memo
        D.print("GameState: whitelistVerifyIncomingPayment - retrievedTransaction.memo: "# debug_show(retrievedTransaction.memo));
        D.print("GameState: whitelistVerifyIncomingPayment - MEMO_PAYMENT: "# debug_show(MEMO_PAYMENT));
        /* if (Nat64.notEqual(retrievedTransaction.memo, MEMO_PAYMENT)) {
            return #Err(#Other("Unsupported Memo"));
        }; */
        // Verify transaction went to Protocol's account
        D.print("GameState: whitelistVerifyIncomingPayment - retrievedTransaction.operation: "# debug_show(retrievedTransaction.operation));
        switch (retrievedTransaction.operation) {
            case (null) {
                D.print("GameState: whitelistVerifyIncomingPayment - retrievedTransaction.operation: null");
                return #Err(#Other("Couldn't verify transaction operation details"));  
            };
            case (?transactionOperation) {
                D.print("GameState: whitelistVerifyIncomingPayment - transactionOperation: "# debug_show(transactionOperation));
                switch (transactionOperation) {
                    case (#Transfer(transferDetails)) {
                        D.print("GameState: whitelistVerifyIncomingPayment - #Transfer transferDetails: "# debug_show(transferDetails));
                        D.print("GameState: whitelistVerifyIncomingPayment - transferDetails.to: "# debug_show(transferDetails.to));
                        D.print("GameState: whitelistVerifyIncomingPayment - PROTOCOL_PRINCIPAL_BLOB: "# debug_show(PROTOCOL_PRINCIPAL_BLOB));
                        D.print("GameState: whitelistVerifyIncomingPayment - toLedgerAccount: "# debug_show(Principal.toLedgerAccount(Principal.fromActor(this), null)));
                        if (Blob.notEqual(transferDetails.to, PROTOCOL_PRINCIPAL_BLOB)) {
                            return #Err(#Other("Transaction didn't go to Protocol's address")); 
                        };
                        switch (checkPayer(transferDetails.from, transferDetails.spender != null, ?transactionEntry.redeemedBy)) {
                            case (?reason) { throw Error.reject(reason); };
                            case (null) {};
                        };
                        // Ensure that paid amount equals price
                        D.print("GameState: whitelistVerifyIncomingPayment - transactionEntry.redeemedFor: "# debug_show(transactionEntry.redeemedFor));
                        switch (transactionEntry.redeemedFor) {
                            case (#MainerCreation(mainerAgentCanisterType)) {
                                D.print("GameState: whitelistVerifyIncomingPayment - #MainerCreation mainerAgentCanisterType: "# debug_show(mainerAgentCanisterType));
                                let E8S_PER_ICP_WITH_BUFFER : Nat64 = 90_000_000; // 10^8 e8s per ICP
                                switch (mainerAgentCanisterType) {
                                    case (#Own) {
                                        D.print("GameState: whitelistVerifyIncomingPayment - #MainerCreation Own transferDetails.amount.e8s: "# debug_show(transferDetails.amount.e8s));
                                        D.print("GameState: whitelistVerifyIncomingPayment - #MainerCreation Own WHITELIST_PRICE_FOR_OWN_MAINER_ICP: "# debug_show(WHITELIST_PRICE_FOR_OWN_MAINER_ICP));
                                        if (transferDetails.amount.e8s < WHITELIST_PRICE_FOR_OWN_MAINER_ICP * E8S_PER_ICP_WITH_BUFFER) {
                                            return #Err(#Other("Transaction didn't pay full price"));
                                        };  
                                    };
                                    case (#ShareAgent) {
                                        D.print("GameState: whitelistVerifyIncomingPayment - #MainerCreation ShareAgent transferDetails.amount.e8s: "# debug_show(transferDetails.amount.e8s));
                                        D.print("GameState: whitelistVerifyIncomingPayment - #MainerCreation ShareAgent WHITELIST_PRICE_FOR_SHARE_AGENT_ICP: "# debug_show(WHITELIST_PRICE_FOR_SHARE_AGENT_ICP));
                                        if (transferDetails.amount.e8s < WHITELIST_PRICE_FOR_SHARE_AGENT_ICP * E8S_PER_ICP_WITH_BUFFER) {
                                            return #Err(#Other("Transaction didn't pay full price"));
                                        };                                
                                    };
                                    case (_) { return #Err(#Other("Unsupported")); }
                                };                             
                            };
                            case (#MainerTopUp(_)) {
                                D.print("GameState: whitelistVerifyIncomingPayment - #MainerTopUp ");
                                // continue as there is no fixed price                             
                            };
                            case (_) { return #Err(#Other("Unsupported")); }
                        };
                        D.print("GameState: whitelistVerifyIncomingPayment - verified: ");
                        let amountPaid = Nat64.toNat(transferDetails.amount.e8s);
                        D.print("GameState: whitelistVerifyIncomingPayment - amountPaid: "# debug_show(amountPaid));
                        return #Ok({
                            amountPaid : Nat = amountPaid;
                            verified : Bool = true;
                        });
                    };
                    case (_) { return #Err(#Other("Transaction wasn't sent correctly")); }
                };
            };
        };
    };

    // Verify an incoming FUNNAI payment to the Protocol (e.g. for top ups)
    private func verifyIncomingFunnaiPayment(transactionEntry : Types.RedeemedTransactionBlock) : async Types.VerifyPaymentResult {
        let getBlocksArgs : TokenLedger.GetBlocksRequest = {
            start : Nat = Nat64.toNat(transactionEntry.paymentTransactionBlockId);
            length : Nat = 1;
        };
        D.print("GameState: verifyIncomingFunnaiPayment - getBlocksArgs: "# debug_show(getBlocksArgs));
        D.print("GameState: verifyIncomingFunnaiPayment - TOKEN_LEDGER_CANISTER_ID: "# debug_show(TOKEN_LEDGER_CANISTER_ID));
        let TokenLedger_Actor : TokenLedger.TOKEN_LEDGER = actor (TOKEN_LEDGER_CANISTER_ID);
        let getTransactionsResponse : TokenLedger.GetTransactionsResponse = try {
            await TokenLedger_Actor.get_transactions(getBlocksArgs);
        } catch (e) {
            throw Error.reject("Couldn't read the payment from the ledger: " # Error.message(e));
        };
        D.print("GameState: verifyIncomingFunnaiPayment - getTransactionsResponse: ");
        D.print("GameState: verifyIncomingFunnaiPayment - getTransactionsResponse.transactions: "# debug_show(getTransactionsResponse.transactions));
        // Verify transaction exists
        if (getTransactionsResponse.transactions.size() < 1) {
            return #Err(#InvalidId);
        };
        D.print("GameState: verifyIncomingFunnaiPayment - getTransactionsResponse.transactions.size(): "# debug_show(getTransactionsResponse.transactions.size()));
        let retrievedTransaction : TokenLedger.Transaction = getTransactionsResponse.transactions[0];
        D.print("GameState: verifyIncomingFunnaiPayment - retrievedTransaction: "# debug_show(retrievedTransaction));
        // Verify transaction went to Protocol's account (i.e. is burn operation)
        D.print("GameState: verifyIncomingFunnaiPayment - retrievedTransaction.burn: "# debug_show(retrievedTransaction.burn));
        switch (retrievedTransaction.burn) {
            case (null) {
                D.print("GameState: verifyIncomingFunnaiPayment - retrievedTransaction.burn: null");
                return #Err(#Other("Couldn't verify transaction operation details"));  
            };
            case (?burnOperation) {
                D.print("GameState: verifyIncomingFunnaiPayment - burnOperation: "# debug_show(burnOperation));
                D.print("GameState: verifyIncomingFunnaiPayment - burnOperation.from: "# debug_show(burnOperation.from));
                D.print("GameState: verifyIncomingFunnaiPayment - transactionEntry.redeemedFor: "# debug_show(transactionEntry.redeemedFor));
                let paidFrom : Blob = Principal.toLedgerAccount(burnOperation.from.owner, burnOperation.from.subaccount);
                switch (checkPayer(paidFrom, burnOperation.spender != null, ?transactionEntry.redeemedBy)) {
                    case (?reason) { throw Error.reject(reason); };
                    case (null) {};
                };
                switch (transactionEntry.redeemedFor) {
                    case (#MainerTopUp(_)) {
                        D.print("GameState: verifyIncomingFunnaiPayment - #MainerTopUp ");
                        // continue as there is no fixed price                             
                    };
                    case (_) { return #Err(#Other("Unsupported")); }
                };
                D.print("GameState: verifyIncomingFunnaiPayment - verified: ");
                let amountPaid = burnOperation.amount;
                D.print("GameState: verifyIncomingFunnaiPayment - amountPaid: "# debug_show(amountPaid));
                return #Ok({
                    amountPaid : Nat = amountPaid;
                    verified : Bool = true;
                });
            };
        };
    };

    // Function for user or Admin to create a new mAIner agent
    public shared (msg) func createUserMainerAgent(mainerCreationInput : Types.MainerCreationInput) : async Types.MainerAgentCanisterResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (PAUSE_PROTOCOL and not Principal.isController(msg.caller)) {
            return #Err(#Other("Protocol is currently paused"));
        };

        let transactionToVerify = mainerCreationInput.paymentTransactionBlockId;
        D.print("GameState: createUserMainerAgent - transactionToVerify: "# debug_show(transactionToVerify));

        // Sanity checks on configuration of mAIner agent
        let mainerConfig : Types.MainerConfigurationInput = mainerCreationInput.mainerConfig;
        switch (mainerConfig.selectedLLM) {
            case (null) {
                // use default model
            };
            case (?#Qwen2_5_500M) {
                // continue
            };
            case (_) { return #Err(#Other("Unsupported")); }
        };
        switch (mainerConfig.mainerAgentCanisterType) {
            case (#Own) {
                // Ensure this transaction block hasn't been redeemed yet (no double spending)
                switch (checkExistingTransactionBlock(transactionToVerify)) {
                    case (false) {
                        // new transaction, continue
                        // Check that not too many mAIners are being created
                        if (isLimitForCreatingMainerReached(mainerConfig.mainerAgentCanisterType)) {
                            return #Err(#Other("Limit of mAIners reached"));
                        };
                    };
                    case (true) {
                        // already redeem transaction
                        return #Err(#Other("Already redeemd this paymentTransactionBlockId " # debug_show(transactionToVerify) )); // no double spending
                    };
                };
            };
            case (#ShareAgent) {
                switch (checkExistingTransactionBlock(transactionToVerify)) {
                    case (false) {
                        // new transaction, continue
                        // Check that not too many mAIners are being created
                        if (isLimitForCreatingMainerReached(mainerConfig.mainerAgentCanisterType)) {
                            return #Err(#Other("Limit of mAIners reached"));
                        };
                    };
                    case (true) {
                        // already redeem transaction
                        return #Err(#Other("Already redeemd this paymentTransactionBlockId " # debug_show(transactionToVerify) )); // no double spending
                    };
                };
            };
            case (#ShareService) {
                // Only a controller is allowed to create a shared service canister
                if (not Principal.isController(msg.caller)) {
                    return #Err(#Unauthorized);
                };
            };
            case (_) { return #Err(#Other("Unsupported")); }
        };

        D.print("GameState: createUserMainerAgent - mainerConfig: "# debug_show(mainerConfig));

        // Verify user's payment for this agent via the TransactionBlockId
        var verifiedPayment : Bool = false;
        var amountPaid : Nat = 0;
        let redeemedFor : Types.RedeemedForOptions = #MainerCreation(mainerConfig.mainerAgentCanisterType);
        let creationTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
        var continueForAdminWithoutPaymentVerification : Bool = false;
        // Testing: comment out this switch statement for testing locally
        switch (mainerConfig.mainerAgentCanisterType) {
            case (#ShareService) {
                // Skip payment verification in case of ShareService, which is created by an Admin (Controller)
                if (not Principal.isController(msg.caller)) {
                    return #Err(#Unauthorized);
                };
                verifiedPayment := true;
            };
            case (_) {
                let transactionEntryToVerify : Types.RedeemedTransactionBlock = {
                    paymentTransactionBlockId : Nat64 = transactionToVerify;
                    creationTimestamp : Nat64 = creationTimestamp;
                    redeemedBy : Principal = msg.caller;
                    redeemedFor : Types.RedeemedForOptions = redeemedFor;
                    amount : Nat = amountPaid; // to be updated
                };
                D.print("GameState: createUserMainerAgent - transactionEntryToVerify: "# debug_show(transactionEntryToVerify));

                let verificationResponse : Types.VerifyPaymentResult = try {
                    await verifyIncomingPayment(transactionEntryToVerify, ?msg.caller);
                } catch (e) {
                    return #Err(#Other("Payment verification failed: " # Error.message(e)));
                };
                D.print("GameState: createUserMainerAgent - verificationResponse: "# debug_show(verificationResponse));
                switch (verificationResponse) {
                    case (#Ok(verificationResult)) {
                        verifiedPayment := verificationResult.verified;
                        amountPaid := verificationResult.amountPaid;
                    };
                    case (_) {
                        // Outcomment this for testing without actual ICP payment
                        if (Principal.isController(msg.caller)) {
                            verifiedPayment := true; 
                            amountPaid := 6 * Constants.CYCLES_TRILLION; // #own needs this much... TODO: amount is in ICP, not cycles
                            continueForAdminWithoutPaymentVerification := true; // continue with creation
                            D.print("GameState: createUserMainerAgent - Payment verification failed, but since caller is Admin (controller), we will continue with creation");
                        } else {
                            return #Err(#Other("Payment verification failed")); 
                        };
                    };
                };
            };
        };

        if (not verifiedPayment) {
            return #Err(#Other("Payment couldn't be verified"));
        }; // Testing: comment out this check for testing locally

        var handleResponse : Types.HandleIncomingFundsResult = #Err(#FailedOperation);
        switch (mainerConfig.mainerAgentCanisterType) {
            case (#ShareService) {
                // Skip handling of funds in case of ShareService, which is created by an Admin (Controller)
                // We do need a value for cyclesForMainer, because it is used by the creation process
                if (not Principal.isController(msg.caller)) {
                    D.print("GameState: createUserMainerAgent - ERROR: Not a controller. Only controllers can create a ShareService.");
                    return #Err(#Unauthorized);
                };
                let cyclesForMainer = cyclesCreateMainerLlmTargetBalance  + costCreateMainerLlm + 
                                      costCreateMcMainerLlm + costCreateMainerCtrl + 
                                      cyclesCreateMainerMarginGs + cyclesCreatemMainerMarginMc + 1 * Constants.CYCLES_MILLION; // 1M for calculation buffer
                handleResponse := #Ok({cyclesForMainer : Nat = cyclesForMainer; cyclesForProtocol : Nat = 0});
            };
            case (_) {
                D.print("GameState: createUserMainerAgent - mainerConfig.mainerAgentCanisterType: "# debug_show(mainerConfig.mainerAgentCanisterType));
                if (Principal.isController(msg.caller) and continueForAdminWithoutPaymentVerification) {
                    D.print("GameState: createUserMainerAgent - continueForAdminWithoutPaymentVerification: true");
                    handleResponse := #Ok({cyclesForMainer : Nat = amountPaid; cyclesForProtocol : Nat = 0});
                } else {
                    let transactionEntry : Types.RedeemedTransactionBlock = {
                        paymentTransactionBlockId : Nat64 = transactionToVerify;
                        creationTimestamp : Nat64 = creationTimestamp;
                        redeemedBy : Principal = msg.caller;
                        redeemedFor : Types.RedeemedForOptions = redeemedFor;
                        amount : Nat = amountPaid;
                    };
                    handleResponse := try {
                        await* redeemPayment(transactionEntry, handleIncomingFunds);
                    } catch (e) {
                        #Err(#Other("The payment could not be handled: " # Error.message(e)));
                    };
                };
            };
        };
        D.print("GameState: createUserMainerAgent - handleResponse: "# debug_show(handleResponse));

        switch (handleResponse) {
            case (#Err(error)) {
                return #Err(error);
            };
            case (#Ok(handleResult)) {
                let mainerSubnets = getMainerSubnets(mainerConfig.mainerAgentCanisterType); // the subnet where the mAIner Controller will be created
                let updatedMainerConfig : Types.MainerConfigurationInput = {
                    mainerAgentCanisterType: Types.MainerAgentCanisterType = mainerConfig.mainerAgentCanisterType;
                    selectedLLM : ?Types.SelectableMainerLLMs = mainerConfig.selectedLLM;
                    cyclesForMainer : Nat = handleResult.cyclesForMainer; // to be used by the creation process
                    subnetCtrl : Text = mainerSubnets.subnetCtrl; // the subnet where the mAIner Controller will be created
                    subnetLlm : Text = mainerSubnets.subnetLlm; // the subnet where the mAIner LLM will be created
                };
                let canisterEntry : Types.OfficialMainerAgentCanister = {
                    address : Text = ""; // To be assigned (when Controller canister is created)
                    subnet : Text = ""; // To be assigned (when Controller canister is created)
                    canisterType: Types.ProtocolCanisterType = #MainerAgent(mainerConfig.mainerAgentCanisterType);
                    creationTimestamp : Nat64 = creationTimestamp;
                    createdBy : Principal = msg.caller; // User (Admin (controller) in case of ShareService)
                    ownedBy : Principal = msg.caller; // User (Admin (controller) in case of ShareService)
                    status : Types.CanisterStatus = #Paid;
                    mainerConfig : Types.MainerConfigurationInput = updatedMainerConfig;
                };
                let newTransactionEntry : Types.RedeemedTransactionBlock = {
                    paymentTransactionBlockId : Nat64 = transactionToVerify;
                    creationTimestamp : Nat64 = canisterEntry.creationTimestamp;
                    redeemedBy : Principal = msg.caller;
                    redeemedFor : Types.RedeemedForOptions = redeemedFor;
                    amount : Nat = amountPaid;
                };
                D.print("GameState: createUserMainerAgent - canisterEntry: "# debug_show(canisterEntry));
                switch (putUserMainerAgent(canisterEntry)) {
                    case (true) {
                        D.print("GameState: createUserMainerAgent - putUserMainerAgent: true");
                        // redeemPayment recorded a real payment; this records the block that an admin gave without one
                        let isRecordedNow : Bool = putRedeemedTransactionBlock(newTransactionEntry);
                        D.print("GameState: createUserMainerAgent - putRedeemedTransactionBlock: " # debug_show(isRecordedNow));
                        return #Ok(canisterEntry);
                    };
                    case (false) {
                        D.print("GameState: createUserMainerAgent - putUserMainerAgent: false");
                        return #Err(#FailedOperation);
                    }
                };
            };
        };
    };

    // mAIners that are being paid or created right now, by owner and creationTimestamp: they have no address yet.
    // Only one call at a time may work on one of them. Transient: a canister only stops for an upgrade once its calls have ended.
    transient let mainerCreationsRunning : HashMap.HashMap<Text, ()> = HashMap.HashMap(0, Text.equal, Text.hash);
    transient let MAINER_CREATION_RUNNING_MESSAGE : Text = "This mAIner is being created right now";

    private func mainerCreationKey(owner : Principal, creationTimestamp : Nat64) : Text {
        Principal.toText(owner) # " " # Nat64.toText(creationTimestamp);
    };

    private func isMainerCreationRunning(creationKey : Text) : Bool {
        mainerCreationsRunning.get(creationKey) != null;
    };

    // Function for whitelisted user or Admin to create the Unlocked mAIner agent
    public shared (msg) func whitelistCreateUserMainerAgent(mainerCreationInput : Types.WhitelistMainerCreationInput) : async Types.MainerAgentCanisterResult {
        let creationKey : Text = mainerCreationKey(msg.caller, mainerCreationInput.creationTimestamp);
        if (isMainerCreationRunning(creationKey)) {
            return #Err(#Other(MAINER_CREATION_RUNNING_MESSAGE));
        };
        mainerCreationsRunning.put(creationKey, ());
        try {
            return await* payUnlockedMainer(mainerCreationInput, msg.caller);
        } catch (e) {
            D.print("GameState: whitelistCreateUserMainerAgent - stopped halfway: " # Error.message(e));
            return #Err(#Other("The mAIner creation stopped halfway: " # Error.message(e)));
        } finally {
            mainerCreationsRunning.delete(creationKey);
        };
    };

    // The caller holds the mAIner in mainerCreationsRunning
    private func payUnlockedMainer(mainerCreationInput : Types.WhitelistMainerCreationInput, caller : Principal) : async* Types.MainerAgentCanisterResult {
        if (Principal.isAnonymous(caller)) {
            return #Err(#Unauthorized);
        };
        if (PAUSE_PROTOCOL and not Principal.isController(caller)) {
            return #Err(#Other("Protocol is currently paused"));
        };
        if (PAUSE_WHITELIST_MAINER_CREATION and not Principal.isController(caller)) {
            return #Err(#Other("Whitelist mAIner creation is currently paused"));
        };

        let transactionToVerify = mainerCreationInput.paymentTransactionBlockId;
        D.print("GameState: whitelistCreateUserMainerAgent - transactionToVerify: "# debug_show(transactionToVerify));

        // Sanity checks on configuration of mAIner agent
        let mainerConfig : Types.MainerConfigurationInput = mainerCreationInput.mainerConfig;
        switch (mainerConfig.selectedLLM) {
            case (null) {
                // use default model
            };
            case (?#Qwen2_5_500M) {
                // continue
            };
            case (_) { return #Err(#Other("Unsupported")); }
        };
        switch (mainerConfig.mainerAgentCanisterType) {
            case (#Own) {
                // Ensure this transaction block hasn't been redeemed yet (no double spending)
                switch (checkExistingTransactionBlock(transactionToVerify)) {
                    case (false) {
                        // new transaction, continue
                        // Check that not too many mAIners are being created
                        if (isLimitForCreatingMainerReached(mainerConfig.mainerAgentCanisterType)) {
                            return #Err(#Other("Limit of mAIners reached"));
                        };
                    };
                    case (true) {
                        // already redeem transaction
                        return #Err(#Other("Already redeemd this paymentTransactionBlockId " # debug_show(transactionToVerify) )); // no double spending
                    };
                };
            };
            case (#ShareAgent) {
                switch (checkExistingTransactionBlock(transactionToVerify)) {
                    case (false) {
                        // new transaction, continue
                        // Check that not too many mAIners are being created
                        if (isLimitForCreatingMainerReached(mainerConfig.mainerAgentCanisterType)) {
                            return #Err(#Other("Limit of mAIners reached"));
                        };
                    };
                    case (true) {
                        // already redeem transaction
                        return #Err(#Other("Already redeemd this paymentTransactionBlockId " # debug_show(transactionToVerify) )); // no double spending
                    };
                };
            };
            case (#ShareService) {
                // Only a controller is allowed to create a shared service canister
                if (not Principal.isController(caller)) {
                    return #Err(#Unauthorized);
                };
            };
            case (_) { return #Err(#Other("Unsupported")); }
        };

        D.print("GameState: whitelistCreateUserMainerAgent - mainerConfig: "# debug_show(mainerConfig));

        // Verify that the user has an unlocked mAIner entry of the mainerAgentCanisterType type (thus is allowed to create the new mAIner)
        switch (getUserMainerAgents(caller)) {
            case (null) {
                return #Err(#Unauthorized);
            };
            case (?userMainerEntries) {
                // Find entry by creationTimestamp as no Controller address exists yet
                switch (List.find<Types.OfficialMainerAgentCanister>(userMainerEntries, func(mainerEntry: Types.OfficialProtocolCanister) : Bool { mainerEntry.creationTimestamp == mainerCreationInput.creationTimestamp } )) {
                    case (null) {
                        return #Err(#InvalidId);
                    };
                    case (?userMainerEntry) {
                        // Sanity checks on userMainerEntry (i.e. info provided is correct and matches entry info)
                        if (userMainerEntry.address != "") {
                            // At this point, no canister should have been created, i.e. no canister address
                            return #Err(#InvalidId);
                        };
                        switch (userMainerEntry.canisterType) {
                            case (#MainerAgent(mainerType)) {
                                if (mainerConfig.mainerAgentCanisterType != mainerType) {
                                    // wrong mAIner type (Own vs Shared)
                                    return #Err(#InvalidId);
                                };
                                // continue
                            };
                            case (_) { return #Err(#Other("Unsupported")); }
                        };
                        switch (userMainerEntry.status) {
                            case (#Unlocked) {
                                // continue
                            };
                            case (#Paid) {
                                return #Err(#Other("Continue with next call in flow"));
                            };
                            case (_) { return #Err(#Other("Unsupported")); }
                        };
                    };
                };
            };
        };

        // Verify user's payment for this agent via the TransactionBlockId
        var verifiedPayment : Bool = false;
        var amountPaid : Nat = 0;
        let redeemedFor : Types.RedeemedForOptions = #MainerCreation(mainerConfig.mainerAgentCanisterType);
        let creationTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
        var continueForAdminWithoutPaymentVerification : Bool = false;
        // Testing: comment out this switch statement for testing locally
        switch (mainerConfig.mainerAgentCanisterType) {
            case (#ShareService) {
                // Skip payment verification in case of ShareService, which is created by an Admin (Controller)
                if (not Principal.isController(caller)) {
                    return #Err(#Unauthorized);
                };
                verifiedPayment := true;
            };
            case (_) {
                let transactionEntryToVerify : Types.RedeemedTransactionBlock = {
                    paymentTransactionBlockId : Nat64 = transactionToVerify;
                    creationTimestamp : Nat64 = creationTimestamp;
                    redeemedBy : Principal = caller;
                    redeemedFor : Types.RedeemedForOptions = redeemedFor;
                    amount : Nat = amountPaid; // to be updated
                };
                D.print("GameState: whitelistCreateUserMainerAgent - transactionEntryToVerify: "# debug_show(transactionEntryToVerify));

                let verificationResponse : Types.VerifyPaymentResult = try {
                    await whitelistVerifyIncomingPayment(transactionEntryToVerify);
                } catch (e) {
                    return #Err(#Other("Payment verification failed: " # Error.message(e)));
                };
                D.print("GameState: whitelistCreateUserMainerAgent - verificationResponse: "# debug_show(verificationResponse));
                switch (verificationResponse) {
                    case (#Ok(verificationResult)) {
                        verifiedPayment := verificationResult.verified;
                        amountPaid := verificationResult.amountPaid;
                    };
                    case (_) {
                        // Outcomment this for testing without actual ICP payment
                        if (Principal.isController(caller)) {
                            verifiedPayment := true; 
                            amountPaid := 6 * Constants.CYCLES_TRILLION; // #own needs this much... TODO: amount is in ICP, not cycles
                            continueForAdminWithoutPaymentVerification := true; // continue with creation
                            D.print("GameState: whitelistCreateUserMainerAgent - Payment verification failed, but since caller is Admin (controller), we will continue with creation");
                        } else {
                            return #Err(#Other("Payment verification failed")); 
                        };
                    };
                };
            };
        };

        if (not verifiedPayment) {
            return #Err(#Other("Payment couldn't be verified"));
        }; // Testing: comment out this check for testing locally

        var handleResponse : Types.HandleIncomingFundsResult = #Err(#FailedOperation);
        switch (mainerConfig.mainerAgentCanisterType) {
            case (#ShareService) {
                // Skip handling of funds in case of ShareService, which is created by an Admin (Controller)
                // We do need a value for cyclesForMainer, because it is used by the creation process
                if (not Principal.isController(caller)) {
                    D.print("GameState: whitelistCreateUserMainerAgent - ERROR: Not a controller. Only controllers can create a ShareService.");
                    return #Err(#Unauthorized);
                };
                let cyclesForMainer = cyclesCreateMainerLlmTargetBalance  + costCreateMainerLlm + 
                                      costCreateMcMainerLlm + costCreateMainerCtrl + 
                                      cyclesCreateMainerMarginGs + cyclesCreatemMainerMarginMc + 1 * Constants.CYCLES_MILLION; // 1M for calculation buffer
                handleResponse := #Ok({cyclesForMainer : Nat = cyclesForMainer; cyclesForProtocol : Nat = 0});
            };
            case (_) {
                D.print("GameState: whitelistCreateUserMainerAgent - mainerConfig.mainerAgentCanisterType: "# debug_show(mainerConfig.mainerAgentCanisterType));
                if (Principal.isController(caller) and continueForAdminWithoutPaymentVerification) {
                    D.print("GameState: whitelistCreateUserMainerAgent - continueForAdminWithoutPaymentVerification: true");
                    handleResponse := #Ok({cyclesForMainer : Nat = amountPaid; cyclesForProtocol : Nat = 0});
                } else {
                    let transactionEntry : Types.RedeemedTransactionBlock = {
                        paymentTransactionBlockId : Nat64 = transactionToVerify;
                        creationTimestamp : Nat64 = mainerCreationInput.creationTimestamp; // Original timestamp (from Unlocked mAIner entry)
                        redeemedBy : Principal = caller;
                        redeemedFor : Types.RedeemedForOptions = redeemedFor;
                        amount : Nat = amountPaid;
                    };
                    handleResponse := try {
                        await* redeemPayment(transactionEntry, whitelistHandleIncomingFunds);
                    } catch (e) {
                        #Err(#Other("The payment could not be handled: " # Error.message(e)));
                    };
                };
            };
        };
        D.print("GameState: whitelistCreateUserMainerAgent - handleResponse: "# debug_show(handleResponse));

        switch (handleResponse) {
            case (#Err(error)) {
                return #Err(error);
            };
            case (#Ok(handleResult)) {
                let mainerSubnets = getMainerSubnets(mainerConfig.mainerAgentCanisterType); // the subnet where the mAIner Controller will be created
                let updatedMainerConfig : Types.MainerConfigurationInput = {
                    mainerAgentCanisterType: Types.MainerAgentCanisterType = mainerConfig.mainerAgentCanisterType;
                    selectedLLM : ?Types.SelectableMainerLLMs = mainerConfig.selectedLLM;
                    cyclesForMainer : Nat = handleResult.cyclesForMainer; // to be used by the creation process
                    subnetCtrl : Text = mainerSubnets.subnetCtrl; // the subnet where the mAIner Controller will be created
                    subnetLlm : Text = mainerSubnets.subnetLlm; // the subnet where the mAIner LLM will be created
                };
                let canisterEntry : Types.OfficialMainerAgentCanister = {
                    address : Text = ""; // To be assigned (when Controller canister is created)
                    subnet : Text = ""; // To be assigned (when Controller canister is created)
                    canisterType: Types.ProtocolCanisterType = #MainerAgent(mainerConfig.mainerAgentCanisterType);
                    creationTimestamp : Nat64 = mainerCreationInput.creationTimestamp; // Original timestamp (from Unlocked mAIner entry)
                    createdBy : Principal = mainerCreationInput.createdBy; // Original creator (usually admin)
                    ownedBy : Principal = caller; // User (Admin (controller) in case of ShareService)
                    status : Types.CanisterStatus = #Paid;
                    mainerConfig : Types.MainerConfigurationInput = updatedMainerConfig;
                };
                let newTransactionEntry : Types.RedeemedTransactionBlock = {
                    paymentTransactionBlockId : Nat64 = transactionToVerify;
                    creationTimestamp : Nat64 = canisterEntry.creationTimestamp;
                    redeemedBy : Principal = caller;
                    redeemedFor : Types.RedeemedForOptions = redeemedFor;
                    amount : Nat = amountPaid;
                };
                D.print("GameState: whitelistCreateUserMainerAgent - canisterEntry: "# debug_show(canisterEntry));
                switch (putUserMainerAgent(canisterEntry)) {
                    case (true) {
                        D.print("GameState: whitelistCreateUserMainerAgent - putUserMainerAgent: true");
                        // redeemPayment recorded a real payment; this records the block that an admin gave without one
                        let isRecordedNow : Bool = putRedeemedTransactionBlock(newTransactionEntry);
                        D.print("GameState: whitelistCreateUserMainerAgent - putRedeemedTransactionBlock: " # debug_show(isRecordedNow));
                        return #Ok(canisterEntry);
                    };
                    case (false) {
                        D.print("GameState: whitelistCreateUserMainerAgent - putUserMainerAgent: false");
                        return #Err(#FailedOperation);
                    }
                };
            };
        };
    };

    // Function for user to create a new mAIner agent Controller canister
    public shared (msg) func spinUpMainerControllerCanister(mainerInfo : Types.OfficialMainerAgentCanister) : async Types.MainerAgentCanisterResult {
        let creationKey : Text = mainerCreationKey(mainerInfo.ownedBy, mainerInfo.creationTimestamp);
        if (isMainerCreationRunning(creationKey)) {
            return #Err(#Other(MAINER_CREATION_RUNNING_MESSAGE));
        };
        mainerCreationsRunning.put(creationKey, ());
        try {
            return await* spinUpPaidMainer(mainerInfo, msg.caller);
        } catch (e) {
            D.print("GameState: spinUpMainerControllerCanister - stopped halfway: " # Error.message(e));
            return #Err(#Other("The mAIner creation stopped halfway: " # Error.message(e)));
        } finally {
            mainerCreationsRunning.delete(creationKey);
        };
    };

    // The caller holds the mAIner in mainerCreationsRunning
    private func spinUpPaidMainer(mainerInfo : Types.OfficialMainerAgentCanister, caller : Principal) : async* Types.MainerAgentCanisterResult {
        if (Principal.isAnonymous(caller)) {
            return #Err(#Unauthorized);
        };
        if (PAUSE_PROTOCOL and not Principal.isController(caller)) {
            return #Err(#Other("Protocol is currently paused"));
        };
        D.print("GameState: spinUpMainerControllerCanister - Entered with mainerInfo: "# debug_show(mainerInfo));

        // Sanity checks on mAIner info
        if (not Principal.equal(mainerInfo.ownedBy, caller)) {
            // Only the same user may continue with the creation flow
            D.print("GameState: spinUpMainerControllerCanister - 01 ");
            return #Err(#Unauthorized);
        };
        if (mainerInfo.address != "") {
            // At this point, no canister should have been created, i.e. no canister address
            D.print("GameState: spinUpMainerControllerCanister - 02 ");
            return #Err(#InvalidId);
        };
        switch (mainerInfo.canisterType) {
            case (#MainerAgent(_)) {
                // continue
            };
            case (_) { return #Err(#Other("Unsupported")); }
        };
        switch (mainerInfo.status) {
            case (#Paid) {
                // continue
            };
            case (#ControllerCreationInProgress) {
                // indicates a retry
                // continue
            };
            case (_) { return #Err(#Other("Unsupported")); }
        };

        // Verify existing mAIner entry
        switch (getUserMainerAgents(caller)) {
            case (null) {
                D.print("GameState: spinUpMainerControllerCanister - 03 ");
                return #Err(#Unauthorized);
            };
            case (?userMainerEntries) {
                // Find entry by creationTimestamp as no Controller address exists yet
                switch (List.find<Types.OfficialMainerAgentCanister>(userMainerEntries, func(mainerEntry: Types.OfficialProtocolCanister) : Bool { mainerEntry.creationTimestamp == mainerInfo.creationTimestamp } )) {
                    case (null) {
                        D.print("GameState: spinUpMainerControllerCanister - 04 ");
                        return #Err(#InvalidId);
                    };
                    case (?userMainerEntry) {
                        D.print("GameState: spinUpMainerControllerCanister - Found userMainerEntry: "# debug_show(userMainerEntry));
                        // Sanity checks on userMainerEntry (i.e. info provided is correct and matches entry info)
                        if (userMainerEntry.address != "") {
                            // At this point, no canister should have been created, i.e. no canister address
                            D.print("GameState: spinUpMainerControllerCanister - 05 ");
                            return #Err(#InvalidId);
                        };
                        switch (userMainerEntry.canisterType) {
                            case (#MainerAgent(_)) {
                                // continue
                            };
                            case (_) { return #Err(#Other("Unsupported")); }
                        };
                        switch (userMainerEntry.status) {
                            case (#Paid) {
                                // continue
                            };
                            case (#ControllerCreationInProgress) {
                                // indicates a retry
                                // continue
                            };
                            case (_) { 
                                D.print("GameState: spinUpMainerControllerCanister - 06 ");
                                return #Err(#Other("Unsupported")); 
                            }
                        };
                        let temporaryEntry : Types.OfficialMainerAgentCanister = {
                            address : Text = userMainerEntry.address;
                            subnet : Text = userMainerEntry.subnet;
                            canisterType: Types.ProtocolCanisterType = userMainerEntry.canisterType;
                            creationTimestamp : Nat64 = userMainerEntry.creationTimestamp;
                            createdBy : Principal = userMainerEntry.createdBy;
                            ownedBy : Principal = userMainerEntry.ownedBy;
                            status : Types.CanisterStatus = #ControllerCreationInProgress; // only field updated
                            mainerConfig : Types.MainerConfigurationInput = userMainerEntry.mainerConfig;
                        };
                        switch (putUserMainerAgent(temporaryEntry)) {
                            case (true) {
                                // continue
                            };
                            case (false) { return #Err(#FailedOperation); }
                        };
                        // Forward creation request to mAIner Creator canister
                        switch (getNextMainerCreatorCanisterEntry()) {
                            case (null) {
                                // This should never happen as it indicates there isn't any mAIner Creator canister registered here
                                D.print("GameState: spinUpMainerControllerCanister - 07 ");
                                return #Err(#Unauthorized);
                            };
                            case (?mainerCreatorEntry) {
                                let creatorCanisterActor = actor(mainerCreatorEntry.address): Types.MainerCreator_Actor;

                                // Get the Shared Service canister entry if of type ShareAgent
                                var associatedCanisterAddress : ?Types.CanisterAddress = null;
                                var associatedCanisterSubnet : Text = "";
                                var mainerAgentCanisterType : Types.MainerAgentCanisterType = #ShareAgent;
                                switch (userMainerEntry.canisterType) {
                                    case (#MainerAgent(#Own)) {
                                        // continue
                                        mainerAgentCanisterType := #Own;
                                    };
                                    case (#MainerAgent(#ShareService)) {
                                        // continue
                                        mainerAgentCanisterType := #ShareService;
                                    };
                                    case (#MainerAgent(#ShareAgent)) {
                                        mainerAgentCanisterType := #ShareAgent;
                                        // if of type ShareAgent, the shareServiceCanisterAddress is provided from the Game State info and added here as associatedCanisterAddress
                                        switch (getNextSharedServiceCanisterEntry()) {
                                            case (null) {
                                                // This should never happen as it indicates there isn't any Shared mAIning Service canister registered here
                                                D.print("GameState: spinUpMainerControllerCanister - There is no Shared mAIning Service canister registered.");
                                                return #Err(#Unauthorized);
                                            };
                                            case (?sharedServiceEntry) {
                                                associatedCanisterAddress := ?sharedServiceEntry.address;
                                                associatedCanisterSubnet := sharedServiceEntry.subnet;
                                                try {
                                                    // Make sure the associated ShareService canister actually exists
                                                    let _ = Principal.fromText(sharedServiceEntry.address); // this will throw an error if it's not a valid canister address
                                                    let associatedControllerCanisterActor = actor (sharedServiceEntry.address) : Types.MainerAgentCtrlbCanister;
                                                    let healthResult = await associatedControllerCanisterActor.health();
                                                    D.print("GameState: spinUpMainerControllerCanister - Associated ShareService canister (" # sharedServiceEntry.address # ") healthResult " # debug_show (healthResult));
                                                    switch (healthResult) {
                                                        case (#Err(error)) {
                                                            return #Err(error);
                                                        };
                                                        case _ {
                                                            // all good, continue
                                                        };
                                                    };
                                                } catch (e) {
                                                    D.print("GameState: spinUpMainerControllerCanister -  failed to validate existence & health of associated ShareService canister: " # debug_show(sharedServiceEntry.address ) # " Error: " # Error.message(e) );
                                                    return #Err(#Other("GameState: spinUpMainerControllerCanister -  failed to validate existence & health of associated ShareService canister: " # debug_show(sharedServiceEntry.address ) #  " Error: " # Error.message(e)));
                                                };
                                            };
                                        };
                                    };
                                    case (_) { return #Err(#Other("Unsupported")); }
                                };

                                let cyclesCreateMainer : Types.CyclesCreateMainer = calculateCyclesCreateMainer(userMainerEntry.mainerConfig.cyclesForMainer, mainerAgentCanisterType);
                                
                                let canisterCreationInput : Types.CanisterCreationConfiguration = {
                                    canisterType : Types.ProtocolCanisterType = userMainerEntry.canisterType;
                                    owner: Principal = userMainerEntry.ownedBy; // User
                                    associatedCanisterAddress : ?Types.CanisterAddress = associatedCanisterAddress; // null for #Own, shareServiceCanisterAddress for ShareAgent
                                    associatedCanisterSubnet : Text = associatedCanisterSubnet;
                                    mainerConfig : Types.MainerConfigurationInput = userMainerEntry.mainerConfig;
                                    userMainerEntryCreationTimestamp : Nat64 = userMainerEntry.creationTimestamp;
                                    userMainerEntryCanisterType : Types.ProtocolCanisterType = userMainerEntry.canisterType;
                                    cyclesCreateMainerctrlGsMc : Nat = cyclesCreateMainer.cyclesCreateMainerctrlGsMc;
                                    cyclesCreateMainerllmGsMc : Nat = cyclesCreateMainer.cyclesCreateMainerllmGsMc;
                                    cyclesCreateMainerctrlMcMainerctrl : Nat = cyclesCreateMainer.cyclesCreateMainerctrlMcMainerctrl;
                                    cyclesCreateMainerllmMcMainerllm : Nat = cyclesCreateMainer.cyclesCreateMainerllmMcMainerllm;
                                };
                                
                                let cyclesAdded = cyclesCreateMainer.cyclesCreateMainerctrlGsMc;
                                D.print("GameState: spinUpMainerControllerCanister - calling Cycles.add for = " # debug_show(cyclesAdded) # " Cycles");
                                Cycles.add<system>(cyclesAdded);

                                D.print("GameState: spinUpMainerControllerCanister - calling creatorCanisterActor.createCanister with canisterCreationInput: "# debug_show(canisterCreationInput));
                                // This only creates the canister and returns:
                                // -> Use await, so we can return the controller's address to frontend
                                let result : Types.CanisterCreationResult = await creatorCanisterActor.createCanister(canisterCreationInput);
                                D.print("GameState: spinUpMainerControllerCanister - createCanister result: "# debug_show(result));

                                switch (result) {
                                    case (#Ok(canisterCreationRecord)) {

                                        // Setup the controller canister (install code & configurations)
                                        let setupCanisterInput : Types.SetupCanisterInput = {
                                            newCanisterId : Text = canisterCreationRecord.newCanisterId;
                                            subnet : Text = canisterCreationRecord.subnet;
                                            configurationInput : Types.CanisterCreationConfiguration = canisterCreationInput;
                                        };
                                        D.print("GameState: spinUpMainerControllerCanister - calling creatorCanisterActor.setupCanister with setupCanisterInput: " # debug_show(setupCanisterInput) );
                                        ignore creatorCanisterActor.setupCanister(setupCanisterInput);

                                        let canisterEntryToAdd : Types.OfficialMainerAgentCanister = {
                                            address : Text = canisterCreationRecord.newCanisterId; // New mAIner Controller canister's id
                                            subnet : Text = canisterCreationRecord.subnet; // New mAIner Controller canister's subnet
                                            canisterType: Types.ProtocolCanisterType = userMainerEntry.canisterType;
                                            creationTimestamp : Nat64 = userMainerEntry.creationTimestamp;
                                            createdBy : Principal = Principal.fromText(mainerCreatorEntry.address); // mAIner Creator
                                            ownedBy : Principal = userMainerEntry.ownedBy; // User
                                            status : Types.CanisterStatus = #Running;
                                            mainerConfig : Types.MainerConfigurationInput = userMainerEntry.mainerConfig;
                                        };
                                        D.print("GameState: spinUpMainerControllerCanister - canisterEntryToAdd: " # debug_show(canisterEntryToAdd) );
                                        ignore increaseTotalProtocolCyclesBurnt(CYCLES_BURNT_MAINER_CREATION);
                                        addMainerAgentCanister_(canisterEntryToAdd);
                                    };
                                    case (_) { return #Err(#FailedOperation); };
                                };            
                            };
                        };
                    };
                };
            };
        };
    };

    // Function for admin to finish the setup of a user's mAIner agent Controller canister (if any issues arose)
    public shared (msg) func completeMainerSetupForUserAdmin(mainerInfo : Types.OfficialMainerAgentCanister) : async Types.MainerAgentCanisterResult {
        let creationKey : Text = mainerCreationKey(mainerInfo.ownedBy, mainerInfo.creationTimestamp);
        if (isMainerCreationRunning(creationKey)) {
            return #Err(#Other(MAINER_CREATION_RUNNING_MESSAGE));
        };
        mainerCreationsRunning.put(creationKey, ());
        try {
            return await* completeMainerSetup(mainerInfo, msg.caller);
        } catch (e) {
            D.print("GameState: completeMainerSetupForUserAdmin - stopped halfway: " # Error.message(e));
            return #Err(#Other("The mAIner creation stopped halfway: " # Error.message(e)));
        } finally {
            mainerCreationsRunning.delete(creationKey);
        };
    };

    // The caller holds the mAIner in mainerCreationsRunning
    private func completeMainerSetup(mainerInfo : Types.OfficialMainerAgentCanister, caller : Principal) : async* Types.MainerAgentCanisterResult {
        if (Principal.isAnonymous(caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(caller)) {
            return #Err(#Unauthorized);
        };
        if (PAUSE_PROTOCOL and not Principal.isController(caller)) {
            return #Err(#Other("Protocol is currently paused"));
        };
        D.print("GameState: completeMainerSetupForUserAdmin - Entered with mainerInfo: "# debug_show(mainerInfo));

        // Sanity checks on mAIner info
        if (Principal.equal(mainerInfo.ownedBy, caller)) {
            D.print("GameState: completeMainerSetupForUserAdmin - 01 ");
            return #Err(#Unauthorized);
        };
        if (mainerInfo.address != "") {
            // At this point, no canister should have been created, i.e. no canister address
            D.print("GameState: completeMainerSetupForUserAdmin - 02 ");
            return #Err(#InvalidId);
        };
        switch (mainerInfo.canisterType) {
            case (#MainerAgent(_)) {
                // continue
            };
            case (_) { return #Err(#Other("Unsupported")); }
        };

        if (mainerInfo.mainerConfig.cyclesForMainer > 40 * Constants.CYCLES_TRILLION) {
            return #Err(#Unauthorized);
        };

        // Verify existing mAIner entry
        switch (getUserMainerAgents(mainerInfo.ownedBy)) {
            case (null) {
                D.print("GameState: completeMainerSetupForUserAdmin - 03 ");
                return #Err(#Unauthorized);
            };
            case (?userMainerEntries) {
                // Find entry by creationTimestamp as no Controller address exists yet
                switch (List.find<Types.OfficialMainerAgentCanister>(userMainerEntries, func(mainerEntry: Types.OfficialProtocolCanister) : Bool { mainerEntry.creationTimestamp == mainerInfo.creationTimestamp } )) {
                    case (null) {
                        D.print("GameState: completeMainerSetupForUserAdmin - 04 ");
                        return #Err(#InvalidId);
                    };
                    case (?userMainerEntry) {
                        D.print("GameState: completeMainerSetupForUserAdmin - Found userMainerEntry: "# debug_show(userMainerEntry));
                        // Sanity checks on userMainerEntry (i.e. info provided is correct and matches entry info)
                        if (userMainerEntry.address != "") {
                            // At this point, no canister should have been created, i.e. no canister address
                            D.print("GameState: completeMainerSetupForUserAdmin - 05 ");
                            return #Err(#InvalidId);
                        };
                        switch (userMainerEntry.canisterType) {
                            case (#MainerAgent(_)) {
                                // continue
                            };
                            case (_) { return #Err(#Other("Unsupported")); }
                        };
                        
                        let temporaryEntry : Types.OfficialMainerAgentCanister = {
                            address : Text = userMainerEntry.address;
                            subnet : Text = userMainerEntry.subnet;
                            canisterType: Types.ProtocolCanisterType = userMainerEntry.canisterType;
                            creationTimestamp : Nat64 = userMainerEntry.creationTimestamp;
                            createdBy : Principal = userMainerEntry.createdBy;
                            ownedBy : Principal = userMainerEntry.ownedBy;
                            status : Types.CanisterStatus = #ControllerCreationInProgress; // only field updated
                            mainerConfig : Types.MainerConfigurationInput = userMainerEntry.mainerConfig;
                        };
                        switch (putUserMainerAgent(temporaryEntry)) {
                            case (true) {
                                // continue
                            };
                            case (false) { return #Err(#FailedOperation); }
                        };
                        // Forward creation request to mAIner Creator canister
                        switch (getNextMainerCreatorCanisterEntry()) {
                            case (null) {
                                // This should never happen as it indicates there isn't any mAIner Creator canister registered here
                                D.print("GameState: completeMainerSetupForUserAdmin - 07 ");
                                return #Err(#Unauthorized);
                            };
                            case (?mainerCreatorEntry) {
                                let creatorCanisterActor = actor(mainerCreatorEntry.address): Types.MainerCreator_Actor;

                                // Get the Shared Service canister entry if of type ShareAgent
                                var associatedCanisterAddress : ?Types.CanisterAddress = null;
                                var associatedCanisterSubnet : Text = "";
                                var mainerAgentCanisterType : Types.MainerAgentCanisterType = #ShareAgent;
                                switch (userMainerEntry.canisterType) {
                                    case (#MainerAgent(#Own)) {
                                        // continue
                                        mainerAgentCanisterType := #Own;
                                    };
                                    case (#MainerAgent(#ShareAgent)) {
                                        mainerAgentCanisterType := #ShareAgent;
                                        // if of type ShareAgent, the shareServiceCanisterAddress is provided from the Game State info and added here as associatedCanisterAddress
                                        switch (getNextSharedServiceCanisterEntry()) {
                                            case (null) {
                                                // This should never happen as it indicates there isn't any Shared mAIning Service canister registered here
                                                D.print("GameState: completeMainerSetupForUserAdmin - There is no Shared mAIning Service canister registered.");
                                                return #Err(#Unauthorized);
                                            };
                                            case (?sharedServiceEntry) {
                                                associatedCanisterAddress := ?sharedServiceEntry.address;
                                                associatedCanisterSubnet := sharedServiceEntry.subnet;
                                                try {
                                                    // Make sure the associated ShareService canister actually exists
                                                    let _ = Principal.fromText(sharedServiceEntry.address); // this will throw an error if it's not a valid canister address
                                                    let associatedControllerCanisterActor = actor (sharedServiceEntry.address) : Types.MainerAgentCtrlbCanister;
                                                    let healthResult = await associatedControllerCanisterActor.health();
                                                    D.print("GameState: completeMainerSetupForUserAdmin - Associated ShareService canister (" # sharedServiceEntry.address # ") healthResult " # debug_show (healthResult));
                                                    switch (healthResult) {
                                                        case (#Err(error)) {
                                                            return #Err(error);
                                                        };
                                                        case _ {
                                                            // all good, continue
                                                        };
                                                    };
                                                } catch (e) {
                                                    D.print("GameState: completeMainerSetupForUserAdmin -  failed to validate existence & health of associated ShareService canister: " # debug_show(sharedServiceEntry.address ) # " Error: " # Error.message(e) );
                                                    return #Err(#Other("GameState: completeMainerSetupForUserAdmin -  failed to validate existence & health of associated ShareService canister: " # debug_show(sharedServiceEntry.address ) #  " Error: " # Error.message(e)));
                                                };
                                            };
                                        };
                                    };
                                    case (_) { return #Err(#Other("Unsupported")); }
                                };

                                // uses cyclesForMainer from input
                                let cyclesCreateMainer : Types.CyclesCreateMainer = calculateCyclesCreateMainer(mainerInfo.mainerConfig.cyclesForMainer, mainerAgentCanisterType);
                                
                                let canisterCreationInput : Types.CanisterCreationConfiguration = {
                                    canisterType : Types.ProtocolCanisterType = userMainerEntry.canisterType;
                                    owner: Principal = userMainerEntry.ownedBy; // User
                                    associatedCanisterAddress : ?Types.CanisterAddress = associatedCanisterAddress; // null for #Own, shareServiceCanisterAddress for ShareAgent
                                    associatedCanisterSubnet : Text = associatedCanisterSubnet;
                                    mainerConfig : Types.MainerConfigurationInput = mainerInfo.mainerConfig; // updated from input
                                    userMainerEntryCreationTimestamp : Nat64 = userMainerEntry.creationTimestamp;
                                    userMainerEntryCanisterType : Types.ProtocolCanisterType = userMainerEntry.canisterType;
                                    cyclesCreateMainerctrlGsMc : Nat = cyclesCreateMainer.cyclesCreateMainerctrlGsMc;
                                    cyclesCreateMainerllmGsMc : Nat = cyclesCreateMainer.cyclesCreateMainerllmGsMc;
                                    cyclesCreateMainerctrlMcMainerctrl : Nat = cyclesCreateMainer.cyclesCreateMainerctrlMcMainerctrl;
                                    cyclesCreateMainerllmMcMainerllm : Nat = cyclesCreateMainer.cyclesCreateMainerllmMcMainerllm;
                                };
                                
                                let cyclesAdded = cyclesCreateMainer.cyclesCreateMainerctrlGsMc;
                                D.print("GameState: completeMainerSetupForUserAdmin - calling Cycles.add for = " # debug_show(cyclesAdded) # " Cycles");
                                Cycles.add<system>(cyclesAdded);

                                D.print("GameState: completeMainerSetupForUserAdmin - calling creatorCanisterActor.createCanister with canisterCreationInput: "# debug_show(canisterCreationInput));
                                // This only creates the canister and returns:
                                // -> Use await, so we can return the controller's address to frontend
                                let result : Types.CanisterCreationResult = await creatorCanisterActor.createCanister(canisterCreationInput);
                                D.print("GameState: completeMainerSetupForUserAdmin - createCanister result: "# debug_show(result));

                                switch (result) {
                                    case (#Ok(canisterCreationRecord)) {

                                        // Setup the controller canister (install code & configurations)
                                        let setupCanisterInput : Types.SetupCanisterInput = {
                                            newCanisterId : Text = canisterCreationRecord.newCanisterId;
                                            subnet : Text = canisterCreationRecord.subnet;
                                            configurationInput : Types.CanisterCreationConfiguration = canisterCreationInput;
                                        };
                                        D.print("GameState: completeMainerSetupForUserAdmin - calling creatorCanisterActor.setupCanister with setupCanisterInput: " # debug_show(setupCanisterInput) );
                                        ignore creatorCanisterActor.setupCanister(setupCanisterInput);

                                        let canisterEntryToAdd : Types.OfficialMainerAgentCanister = {
                                            address : Text = canisterCreationRecord.newCanisterId; // New mAIner Controller canister's id
                                            subnet : Text = canisterCreationRecord.subnet; // New mAIner Controller canister's subnet
                                            canisterType: Types.ProtocolCanisterType = userMainerEntry.canisterType;
                                            creationTimestamp : Nat64 = userMainerEntry.creationTimestamp;
                                            createdBy : Principal = Principal.fromText(mainerCreatorEntry.address); // mAIner Creator
                                            ownedBy : Principal = userMainerEntry.ownedBy; // User
                                            status : Types.CanisterStatus = #Running;
                                            mainerConfig : Types.MainerConfigurationInput = mainerInfo.mainerConfig; // updated from input
                                        };
                                        D.print("GameState: completeMainerSetupForUserAdmin - canisterEntryToAdd: " # debug_show(canisterEntryToAdd) );
                                        ignore increaseTotalProtocolCyclesBurnt(CYCLES_BURNT_MAINER_CREATION);
                                        addMainerAgentCanister_(canisterEntryToAdd);
                                    };
                                    case (_) { return #Err(#FailedOperation); };
                                };            
                            };
                        };
                    };
                };
            };
        };
    };

    // Function for admin to create a new mAIner agent Controller canister for a user
    public shared (msg) func spinUpMainerControllerCanisterForUserAdmin(mainerInfo : Types.OfficialMainerAgentCanister) : async Types.MainerAgentCanisterResult {
        let creationTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
        let creationKey : Text = mainerCreationKey(mainerInfo.ownedBy, creationTimestamp);
        if (isMainerCreationRunning(creationKey)) {
            return #Err(#Other(MAINER_CREATION_RUNNING_MESSAGE));
        };
        mainerCreationsRunning.put(creationKey, ());
        try {
            return await* spinUpMainerForUser(mainerInfo, msg.caller, creationTimestamp);
        } catch (e) {
            D.print("GameState: spinUpMainerControllerCanisterForUserAdmin - stopped halfway: " # Error.message(e));
            return #Err(#Other("The mAIner creation stopped halfway: " # Error.message(e)));
        } finally {
            mainerCreationsRunning.delete(creationKey);
        };
    };

    // The caller holds the mAIner in mainerCreationsRunning
    private func spinUpMainerForUser(mainerInfo : Types.OfficialMainerAgentCanister, caller : Principal, creationTimestamp : Nat64) : async* Types.MainerAgentCanisterResult {
        if (Principal.isAnonymous(caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(caller)) {
            return #Err(#Unauthorized);
        };
        if (PAUSE_PROTOCOL and not Principal.isController(caller)) {
            return #Err(#Other("Protocol is currently paused"));
        };
        D.print("GameState: spinUpMainerControllerCanisterForUserAdmin - Entered with mainerInfo: "# debug_show(mainerInfo));

        // Sanity checks on mAIner info
        if (Principal.equal(mainerInfo.ownedBy, caller)) {
            D.print("GameState: spinUpMainerControllerCanisterForUserAdmin - 01 ");
            return #Err(#Unauthorized);
        };
        if (mainerInfo.address != "") {
            // At this point, no canister should have been created, i.e. no canister address
            D.print("GameState: spinUpMainerControllerCanisterForUserAdmin - 02 ");
            return #Err(#InvalidId);
        };
        switch (mainerInfo.canisterType) {
            case (#MainerAgent(_)) {
                // continue
            };
            case (_) { return #Err(#Other("Unsupported")); }
        };
        switch (mainerInfo.status) {
            case (#Paid) {
                // continue
            };
            case (#ControllerCreationInProgress) {
                // indicates a retry
                // continue
            };
            case (_) { return #Err(#Other("Unsupported")); }
        };
        if (mainerInfo.mainerConfig.cyclesForMainer > 40 * Constants.CYCLES_TRILLION) {
            return #Err(#Unauthorized);
        };

        let temporaryEntry : Types.OfficialMainerAgentCanister = {
            address : Text = mainerInfo.address;
            subnet : Text = mainerInfo.subnet;
            canisterType: Types.ProtocolCanisterType = mainerInfo.canisterType;
            creationTimestamp : Nat64 = creationTimestamp;
            createdBy : Principal = caller;
            ownedBy : Principal = mainerInfo.ownedBy;
            status : Types.CanisterStatus = #ControllerCreationInProgress; // only field updated
            mainerConfig : Types.MainerConfigurationInput = mainerInfo.mainerConfig;
        };
        switch (putUserMainerAgent(temporaryEntry)) {
            case (true) {
                // continue
            };
            case (false) { return #Err(#FailedOperation); }
        };
        // Forward creation request to mAIner Creator canister
        switch (getNextMainerCreatorCanisterEntry()) {
            case (null) {
                // This should never happen as it indicates there isn't any mAIner Creator canister registered here
                D.print("GameState: spinUpMainerControllerCanisterForUserAdmin - 07 ");
                return #Err(#Unauthorized);
            };
            case (?mainerCreatorEntry) {
                let creatorCanisterActor = actor(mainerCreatorEntry.address): Types.MainerCreator_Actor;

                // Get the Shared Service canister entry if of type ShareAgent
                var associatedCanisterAddress : ?Types.CanisterAddress = null;
                var associatedCanisterSubnet : Text = "";
                var mainerAgentCanisterType : Types.MainerAgentCanisterType = #ShareAgent;
                switch (mainerInfo.canisterType) {
                    case (#MainerAgent(#Own)) {
                        // continue
                        mainerAgentCanisterType := #Own;
                    };
                    case (#MainerAgent(#ShareService)) {
                        // continue
                        mainerAgentCanisterType := #ShareService;
                    };
                    case (#MainerAgent(#ShareAgent)) {
                        mainerAgentCanisterType := #ShareAgent;
                        // if of type ShareAgent, the shareServiceCanisterAddress is provided from the Game State info and added here as associatedCanisterAddress
                        switch (getNextSharedServiceCanisterEntry()) {
                            case (null) {
                                // This should never happen as it indicates there isn't any Shared mAIning Service canister registered here
                                D.print("GameState: spinUpMainerControllerCanisterForUserAdmin - There is no Shared mAIning Service canister registered.");
                                return #Err(#Unauthorized);
                            };
                            case (?sharedServiceEntry) {
                                associatedCanisterAddress := ?sharedServiceEntry.address;
                                associatedCanisterSubnet := sharedServiceEntry.subnet;
                                try {
                                    // Make sure the associated ShareService canister actually exists
                                    let _ = Principal.fromText(sharedServiceEntry.address); // this will throw an error if it's not a valid canister address
                                    let associatedControllerCanisterActor = actor (sharedServiceEntry.address) : Types.MainerAgentCtrlbCanister;
                                    let healthResult = await associatedControllerCanisterActor.health();
                                    D.print("GameState: spinUpMainerControllerCanisterForUserAdmin - Associated ShareService canister (" # sharedServiceEntry.address # ") healthResult " # debug_show (healthResult));
                                    switch (healthResult) {
                                        case (#Err(error)) {
                                            return #Err(error);
                                        };
                                        case _ {
                                            // all good, continue
                                        };
                                    };
                                } catch (e) {
                                    D.print("GameState: spinUpMainerControllerCanisterForUserAdmin -  failed to validate existence & health of associated ShareService canister: " # debug_show(sharedServiceEntry.address ) # " Error: " # Error.message(e) );
                                    return #Err(#Other("GameState: spinUpMainerControllerCanisterForUserAdmin -  failed to validate existence & health of associated ShareService canister: " # debug_show(sharedServiceEntry.address ) #  " Error: " # Error.message(e)));
                                };
                            };
                        };
                    };
                    case (_) { return #Err(#Other("Unsupported")); }
                };

                let cyclesCreateMainer : Types.CyclesCreateMainer = calculateCyclesCreateMainer(mainerInfo.mainerConfig.cyclesForMainer, mainerAgentCanisterType);
                
                let canisterCreationInput : Types.CanisterCreationConfiguration = {
                    canisterType : Types.ProtocolCanisterType = temporaryEntry.canisterType;
                    owner: Principal = temporaryEntry.ownedBy; // User
                    associatedCanisterAddress : ?Types.CanisterAddress = associatedCanisterAddress; // null for #Own, shareServiceCanisterAddress for ShareAgent
                    associatedCanisterSubnet : Text = associatedCanisterSubnet;
                    mainerConfig : Types.MainerConfigurationInput = temporaryEntry.mainerConfig;
                    userMainerEntryCreationTimestamp : Nat64 = temporaryEntry.creationTimestamp;
                    userMainerEntryCanisterType : Types.ProtocolCanisterType = temporaryEntry.canisterType;
                    cyclesCreateMainerctrlGsMc : Nat = cyclesCreateMainer.cyclesCreateMainerctrlGsMc;
                    cyclesCreateMainerllmGsMc : Nat = cyclesCreateMainer.cyclesCreateMainerllmGsMc;
                    cyclesCreateMainerctrlMcMainerctrl : Nat = cyclesCreateMainer.cyclesCreateMainerctrlMcMainerctrl;
                    cyclesCreateMainerllmMcMainerllm : Nat = cyclesCreateMainer.cyclesCreateMainerllmMcMainerllm;
                };
                
                let cyclesAdded = cyclesCreateMainer.cyclesCreateMainerctrlGsMc;
                D.print("GameState: spinUpMainerControllerCanisterForUserAdmin - calling Cycles.add for = " # debug_show(cyclesAdded) # " Cycles");
                Cycles.add<system>(cyclesAdded);

                D.print("GameState: spinUpMainerControllerCanisterForUserAdmin - calling creatorCanisterActor.createCanister with canisterCreationInput: "# debug_show(canisterCreationInput));
                // This only creates the canister and returns:
                // -> Use await, so we can return the controller's address to frontend
                let result : Types.CanisterCreationResult = await creatorCanisterActor.createCanister(canisterCreationInput);
                D.print("GameState: spinUpMainerControllerCanisterForUserAdmin - createCanister result: "# debug_show(result));

                switch (result) {
                    case (#Ok(canisterCreationRecord)) {

                        // Setup the controller canister (install code & configurations)
                        let setupCanisterInput : Types.SetupCanisterInput = {
                            newCanisterId : Text = canisterCreationRecord.newCanisterId;
                            subnet : Text = canisterCreationRecord.subnet;
                            configurationInput : Types.CanisterCreationConfiguration = canisterCreationInput;
                        };
                        D.print("GameState: spinUpMainerControllerCanisterForUserAdmin - calling creatorCanisterActor.setupCanister with setupCanisterInput: " # debug_show(setupCanisterInput) );
                        ignore creatorCanisterActor.setupCanister(setupCanisterInput);

                        let canisterEntryToAdd : Types.OfficialMainerAgentCanister = {
                            address : Text = canisterCreationRecord.newCanisterId; // New mAIner Controller canister's id
                            subnet : Text = canisterCreationRecord.subnet; // New mAIner Controller canister's subnet
                            canisterType: Types.ProtocolCanisterType = temporaryEntry.canisterType;
                            creationTimestamp : Nat64 = temporaryEntry.creationTimestamp;
                            createdBy : Principal = temporaryEntry.createdBy; // Admin
                            ownedBy : Principal = temporaryEntry.ownedBy; // User
                            status : Types.CanisterStatus = #Running;
                            mainerConfig : Types.MainerConfigurationInput = temporaryEntry.mainerConfig;
                        };
                        D.print("GameState: spinUpMainerControllerCanisterForUserAdmin - canisterEntryToAdd: " # debug_show(canisterEntryToAdd) );
                        ignore increaseTotalProtocolCyclesBurnt(CYCLES_BURNT_MAINER_CREATION);
                        addMainerAgentCanister_(canisterEntryToAdd);
                    };
                    case (_) { return #Err(#FailedOperation); };
                };            
            };
        };
    };

    // Function for Admin to upgrade an existing mAIner agent controller
    public shared (msg) func upgradeMainerControllerAdmin(mainerctrlUpgradeInput : Types.MainerctrlUpgradeInput) : async Types.MainerAgentCanisterResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        let canisterAddress : Text = mainerctrlUpgradeInput.canisterAddress;
        D.print("GameState: upgradeMainerControllerAdmin - canister to upgrade: " # canisterAddress);

        switch (getMainerAgentCanister(canisterAddress)) {
            case (null) { 
                D.print("GameState: upgradeMainerControllerAdmin - ERROR: canister to upgrade is not found: " # canisterAddress);
                return #Err(#Other("Canister to upgrade is not found: " # canisterAddress )); 
            };
            case (?mainerAgentEntry) {
                // Forward upgrade request to mAIner Creator canister
                switch (getNextMainerCreatorCanisterEntry()) {
                    case (null) {
                        // This should never happen as it indicates there isn't any mAIner Creator canister registered here
                        D.print("GameState: upgradeMainerControllerAdmin - No mAIner Creator canister registered.");
                        return #Err(#Unauthorized);
                    };
                    case (?mainerCreatorEntry) {
                        let creatorCanisterActor = actor(mainerCreatorEntry.address): Types.MainerCreator_Actor;

                        // Get the Shared Service canister entry if of type ShareAgent
                        var associatedCanisterAddress : ?Types.CanisterAddress = null;
                        var associatedCanisterSubnet : Text = "";
                        var mainerAgentCanisterType : Types.MainerAgentCanisterType = #ShareAgent;
                        switch (mainerAgentEntry.canisterType) {
                            case (#MainerAgent(#Own)) {
                                // continue
                                mainerAgentCanisterType := #Own;
                            };
                            case (#MainerAgent(#ShareService)) {
                                // continue
                                mainerAgentCanisterType := #ShareService;
                            };
                            case (#MainerAgent(#ShareAgent)) {
                                mainerAgentCanisterType := #ShareAgent;
                                // if of type ShareAgent, the shareServiceCanisterAddress is provided from the Game State info and added here as associatedCanisterAddress
                                switch (getNextSharedServiceCanisterEntry()) {
                                    case (null) {
                                        // This should never happen as it indicates there isn't any Shared mAIning Service canister registered here
                                        D.print("GameState: upgradeMainerControllerAdmin - There is no Shared mAIning Service canister registered.");
                                        return #Err(#Unauthorized);
                                    };
                                    case (?sharedServiceEntry) {
                                        associatedCanisterAddress := ?sharedServiceEntry.address;
                                        associatedCanisterSubnet := sharedServiceEntry.subnet;
                                        try {
                                            // Make sure the associated ShareService canister actually exists
                                            let _ = Principal.fromText(sharedServiceEntry.address); // this will throw an error if it's not a valid canister address
                                            let associatedControllerCanisterActor = actor (sharedServiceEntry.address) : Types.MainerAgentCtrlbCanister;
                                            let healthResult = await associatedControllerCanisterActor.health();
                                            D.print("GameState: upgradeMainerControllerAdmin - Associated ShareService (" # sharedServiceEntry.address # ") canister healthResult" # debug_show (healthResult));
                                            switch (healthResult) {
                                                case (#Err(error)) {
                                                    return #Err(error);
                                                };
                                                case _ {
                                                    // all good, continue
                                                };
                                            };
                                        } catch (e) {
                                            D.print("GameState: upgradeMainerControllerAdmin -  failed to validate existence & health of associated ShareService canister: " # debug_show(sharedServiceEntry.address ) # " Error: " # Error.message(e) );
                                            return #Err(#Other("GameState: upgradeMainerControllerAdmin -  failed to validate existence & health of associated ShareService canister: " # debug_show(sharedServiceEntry.address ) #  " Error: " # Error.message(e)));
                                        };
                                    };
                                };
                            };
                            case (_) { return #Err(#Other("Unsupported")); }
                        };

                        let cyclesAdded = cyclesUpgradeMainerctrlGsMc;
                        D.print("GameState: upgradeMainerControllerAdmin - calling Cycles.add for = " # debug_show(cyclesAdded) # " Cycles");
                        Cycles.add<system>(cyclesAdded);

                        let upgradeMainerctrlInput : Types.UpgradeMainerctrlInput = {
                            mainerAgentEntry : Types.OfficialMainerAgentCanister = mainerAgentEntry; // Canister to upgrade
                            associatedCanisterAddress : ?Types.CanisterAddress = associatedCanisterAddress; // null for #Own, shareServiceCanisterAddress for ShareAgent
                            associatedCanisterSubnet : Text = associatedCanisterSubnet;
                            cyclesUpgradeMainerctrlGsMc : Nat = cyclesUpgradeMainerctrlGsMc;
                            cyclesUpgradeMainerctrlMcMainerctrl : Nat = cyclesUpgradeMainerctrlMcMainerctrl;
                        };
                        D.print("GameState: upgradeMainerControllerAdmin - calling creatorCanisterActor.upgradeMainerctrl with canisterCreationInput: " # debug_show(upgradeMainerctrlInput) );
                        ignore creatorCanisterActor.upgradeMainerctrl(upgradeMainerctrlInput);

                        // Update the status of the mAIner agent entry to indicate that the upgrade is in progress
                        let canisterEntryToAdd : Types.OfficialMainerAgentCanister = {
                            address : Text = mainerAgentEntry.address; 
                            subnet : Text = mainerAgentEntry.subnet; 
                            canisterType: Types.ProtocolCanisterType = mainerAgentEntry.canisterType;
                            creationTimestamp : Nat64 = mainerAgentEntry.creationTimestamp;
                            createdBy : Principal = mainerAgentEntry.createdBy; 
                            ownedBy : Principal = mainerAgentEntry.ownedBy;
                            status : Types.CanisterStatus = #Other("Controller Upgrade in Progress");
                            mainerConfig : Types.MainerConfigurationInput = mainerAgentEntry.mainerConfig;
                        };
                        D.print("GameState: upgradeMainerControllerAdmin - canisterEntryToAdd: " # debug_show(canisterEntryToAdd) );
                        // ignore increaseTotalProtocolCyclesBurnt(CYCLES_BURNT_MAINER_CREATION);
                        addMainerAgentCanister_(canisterEntryToAdd);            
                    };
                };
            };
        };
    };

    // Function for Admin to reinstall an existing mAIner agent controller
    public shared (msg) func reinstallMainerControllerAdmin(mainerctrlReinstallInput : Types.MainerctrlReinstallInput) : async Types.MainerAgentCanisterResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        let canisterAddress : Text = mainerctrlReinstallInput.canisterAddress;
        D.print("GameState: reinstallMainerControllerAdmin - canister to reinstall: " # canisterAddress);

        switch (getMainerAgentCanister(canisterAddress)) {
            case (null) { 
                D.print("GameState: reinstallMainerControllerAdmin - ERROR: canister to reinstall is not found: " # canisterAddress);
                return #Err(#Other("Canister to reinstall is not found: " # canisterAddress )); 
            };
            case (?mainerAgentEntry) {
                // Forward upgrade request to mAIner Creator canister
                switch (getNextMainerCreatorCanisterEntry()) {
                    case (null) {
                        // This should never happen as it indicates there isn't any mAIner Creator canister registered here
                        D.print("GameState: reinstallMainerControllerAdmin - No mAIner Creator canister registered.");
                        return #Err(#Unauthorized);
                    };
                    case (?mainerCreatorEntry) {
                        let creatorCanisterActor = actor(mainerCreatorEntry.address): Types.MainerCreator_Actor;

                        // Get the Shared Service canister entry if of type ShareAgent
                        var associatedCanisterAddress : ?Types.CanisterAddress = null;
                        var associatedCanisterSubnet : Text = "";
                        var mainerAgentCanisterType : Types.MainerAgentCanisterType = #ShareAgent;
                        switch (mainerAgentEntry.canisterType) {
                            case (#MainerAgent(#Own)) {
                                // continue
                                mainerAgentCanisterType := #Own;
                            };
                            case (#MainerAgent(#ShareService)) {
                                // continue
                                mainerAgentCanisterType := #ShareService;
                            };
                            case (#MainerAgent(#ShareAgent)) {
                                mainerAgentCanisterType := #ShareAgent;
                                // if of type ShareAgent, the shareServiceCanisterAddress is provided from the Game State info and added here as associatedCanisterAddress
                                switch (getNextSharedServiceCanisterEntry()) {
                                    case (null) {
                                        // This should never happen as it indicates there isn't any Shared mAIning Service canister registered here
                                        D.print("GameState: reinstallMainerControllerAdmin - There is no Shared mAIning Service canister registered.");
                                        return #Err(#Unauthorized);
                                    };
                                    case (?sharedServiceEntry) {
                                        associatedCanisterAddress := ?sharedServiceEntry.address;
                                        associatedCanisterSubnet := sharedServiceEntry.subnet;
                                        try {
                                            // Make sure the associated ShareService canister actually exists
                                            let _ = Principal.fromText(sharedServiceEntry.address); // this will throw an error if it's not a valid canister address
                                            let associatedControllerCanisterActor = actor (sharedServiceEntry.address) : Types.MainerAgentCtrlbCanister;
                                            let healthResult = await associatedControllerCanisterActor.health();
                                            D.print("GameState: reinstallMainerControllerAdmin - Associated ShareService (" # sharedServiceEntry.address # ") canister healthResult" # debug_show (healthResult));
                                            switch (healthResult) {
                                                case (#Err(error)) {
                                                    return #Err(error);
                                                };
                                                case _ {
                                                    // all good, continue
                                                };
                                            };
                                        } catch (e) {
                                            D.print("GameState: reinstallMainerControllerAdmin -  failed to validate existence & health of associated ShareService canister: " # debug_show(sharedServiceEntry.address ) # " Error: " # Error.message(e) );
                                            return #Err(#Other("GameState: reinstallMainerControllerAdmin -  failed to validate existence & health of associated ShareService canister: " # debug_show(sharedServiceEntry.address ) #  " Error: " # Error.message(e)));
                                        };
                                    };
                                };
                            };
                            case (_) { return #Err(#Other("Unsupported")); }
                        };

                        let cyclesAdded = cyclesReinstallMainerctrlGsMc;
                        D.print("GameState: reinstallMainerControllerAdmin - calling Cycles.add for = " # debug_show(cyclesAdded) # " Cycles");
                        Cycles.add<system>(cyclesAdded);

                        let reinstallMainerctrlInput : Types.ReinstallMainerctrlInput = {
                            mainerAgentEntry : Types.OfficialMainerAgentCanister = mainerAgentEntry; // Canister to upgrade
                            associatedCanisterAddress : ?Types.CanisterAddress = associatedCanisterAddress; // null for #Own, shareServiceCanisterAddress for ShareAgent
                            associatedCanisterSubnet : Text = associatedCanisterSubnet;
                            cyclesReinstallMainerctrlGsMc : Nat = cyclesReinstallMainerctrlGsMc;
                            cyclesReinstallMainerctrlMcMainerctrl : Nat = cyclesReinstallMainerctrlMcMainerctrl;
                        };
                        D.print("GameState: reinstallMainerControllerAdmin - calling creatorCanisterActor.reinstallMainerctrl with canisterCreationInput: " # debug_show(reinstallMainerctrlInput) );
                        ignore creatorCanisterActor.reinstallMainerctrl(reinstallMainerctrlInput);

                        // Update the status of the mAIner agent entry to indicate that the upgrade is in progress
                        let canisterEntryToAdd : Types.OfficialMainerAgentCanister = {
                            address : Text = mainerAgentEntry.address; 
                            subnet : Text = mainerAgentEntry.subnet; 
                            canisterType: Types.ProtocolCanisterType = mainerAgentEntry.canisterType;
                            creationTimestamp : Nat64 = mainerAgentEntry.creationTimestamp;
                            createdBy : Principal = mainerAgentEntry.createdBy; 
                            ownedBy : Principal = mainerAgentEntry.ownedBy;
                            status : Types.CanisterStatus = #Other("Controller Reinstall in Progress");
                            mainerConfig : Types.MainerConfigurationInput = mainerAgentEntry.mainerConfig;
                        };
                        D.print("GameState: reinstallMainerControllerAdmin - canisterEntryToAdd: " # debug_show(canisterEntryToAdd) );
                        // ignore increaseTotalProtocolCyclesBurnt(CYCLES_BURNT_MAINER_CREATION);
                        addMainerAgentCanister_(canisterEntryToAdd);            
                    };
                };
            };
        };
    };

    // Function for user to set up an LLM for a mAIner agent
    public shared (msg) func setUpMainerLlmCanister(mainerInfo : Types.OfficialMainerAgentCanister) : async Types.SetUpMainerLlmCanisterResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (PAUSE_PROTOCOL and not Principal.isController(msg.caller)) {
            return #Err(#Other("Protocol is currently paused"));
        };

        // For now, only Controller canisters are allowed to add LLMs to mAIners
        // This is temporary solution to ensure we scale the system appropriately
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        // Sanity checks on mAIner info
        if (not Principal.equal(mainerInfo.ownedBy, msg.caller)) {
            // Only the same user may continue with the creation flow
            return #Err(#Unauthorized);
        };
        if (mainerInfo.address == "") {
            // At this point, the mAIner Controller canister should have been created
            return #Err(#InvalidId);
        };
        switch (mainerInfo.canisterType) {
            case (#MainerAgent(#Own)) {
                // mAIners of type Own may have dedicated LLMs attached
                // continue
            };
            case (#MainerAgent(#ShareService)) {
                // mAIners of type ShareService may have dedicated LLMs attached
                // continue
            };
            case (_) { 
                D.print("GameState: setUpMainerLlmCanister - Unsupported mainerInfo.canisterType: " # debug_show(mainerInfo.canisterType) );
                return #Err(#Other("Unsupported")); 
            }
        };
        switch (mainerInfo.status) {
            case (#ControllerCreated) {
                // continue
            };
            case (#LlmSetupInProgress(_)) {
                // indicates a retry
                // continue
            };
            case (_) { 
                D.print("GameState: setUpMainerLlmCanister - Unsupported mainerInfo.status: " # debug_show(mainerInfo.status) );
                return #Err(#Other("Unsupported")); }
        };

        // Verify existing mAIner entry
        switch (getUserMainerAgents(msg.caller)) {
            case (null) {
                return #Err(#Unauthorized);
            };
            case (?userMainerEntries) {
                switch (List.find<Types.OfficialMainerAgentCanister>(userMainerEntries, func(mainerEntry: Types.OfficialMainerAgentCanister) : Bool { mainerEntry.address == mainerInfo.address } )) {
                    case (null) {
                        return #Err(#InvalidId);
                    };
                    case (?userMainerEntry) {
                        // Sanity checks on userMainerEntry (i.e. address provided is correct and matches entry info)
                        var mainerAgentCanisterType : Types.MainerAgentCanisterType = #Own;
                        switch (userMainerEntry.canisterType) {
                            case (#MainerAgent(#Own)) {
                                mainerAgentCanisterType := #Own;
                                // mAIners of type Own may have dedicated LLMs attached
                                // continue
                            };
                            case (#MainerAgent(#ShareService)) {
                                mainerAgentCanisterType := #ShareService;
                                // mAIners of type ShareService may have dedicated LLMs attached
                                // continue
                            };
                            case (_) { 
                                D.print("GameState: setUpMainerLlmCanister - Unsupported userMainerEntry.canisterType: " # debug_show(userMainerEntry.canisterType) );
                                return #Err(#Other("Unsupported")); 
                            }
                        };
                        // These checks are dangerous.
                        // for example, if something went wrong with setup of LLM before, the status may be set to #LlmSetupInProgress(#CanisterCreated)
                        // and we are not able to add an LLM canister -> the controller is stuck
                        switch (userMainerEntry.status) {
                            case (#ControllerCreated) {
                                // continue
                            };
                            case (#LlmSetupInProgress(_)) {
                                // indicates a retry
                                // continue
                            };
                            case (_) { 
                                D.print("GameState: setUpMainerLlmCanister - Unsupported userMainerEntry.status: " # debug_show(userMainerEntry.status) );
                                return #Err(#Other("Unsupported userMainerEntry.status: " # debug_show(userMainerEntry.status))); 
                            }
                        };

                        // ------------------------------------------------------
                        // Update subnet settings for the controller
                        let mainerSubnets = getMainerSubnets(userMainerEntry.mainerConfig.mainerAgentCanisterType); // the subnet where the mAIner Controller will be created
                        let updatedMainerConfig : Types.MainerConfigurationInput = {
                            mainerAgentCanisterType: Types.MainerAgentCanisterType = userMainerEntry.mainerConfig.mainerAgentCanisterType;
                            selectedLLM : ?Types.SelectableMainerLLMs = userMainerEntry.mainerConfig.selectedLLM;
                            cyclesForMainer : Nat = userMainerEntry.mainerConfig.cyclesForMainer; // to be used by the creation process
                            subnetCtrl : Text = userMainerEntry.mainerConfig.subnetCtrl; // the subnet where the mAIner Controller was created - do not modify
                            subnetLlm : Text = mainerSubnets.subnetLlm; // the subnet where the mAIner LLM will be created - Admin sets this prior to calling this function...
                        };

                        // Update status of the controller (usermAInerEntry) to LlmSetupInProgress
                        let temporaryEntry : Types.OfficialMainerAgentCanister = {
                            address : Text = userMainerEntry.address;
                            subnet : Text = userMainerEntry.subnet;
                            canisterType: Types.ProtocolCanisterType = userMainerEntry.canisterType;
                            creationTimestamp : Nat64 = userMainerEntry.creationTimestamp; // for deduplication by putUserMainerAgent
                            createdBy : Principal = userMainerEntry.createdBy;
                            ownedBy : Principal = userMainerEntry.ownedBy;
                            status : Types.CanisterStatus = #LlmSetupInProgress(#CanisterCreationInProgress); // field updated
                            mainerConfig : Types.MainerConfigurationInput = updatedMainerConfig; // field updated with new subnetLlm
                        };
                        switch (putUserMainerAgent(temporaryEntry)) {
                            case (true) {
                                // continue
                            };
                            case (false) { return #Err(#FailedOperation); }
                        };
                        let _ = putMainerAgentCanister(userMainerEntry.address, temporaryEntry);
                        // ------------------------------------------------------
                        
                        // Forward creation request to mAIner Creator canister
                        switch (getNextMainerCreatorCanisterEntry()) {
                            case (null) {
                                // This should never happen as it indicates there isn't any mAIner Creator canister registered here
                                return #Err(#Unauthorized);
                            };
                            case (?mainerCreatorEntry) {
                                let creatorCanisterActor = actor(mainerCreatorEntry.address): Types.MainerCreator_Actor;
                                
                                let cyclesCreateMainer : Types.CyclesCreateMainer = calculateCyclesCreateMainer(userMainerEntry.mainerConfig.cyclesForMainer, mainerAgentCanisterType);
                                
                                let canisterCreationInput : Types.CanisterCreationConfiguration = {
                                    canisterType : Types.ProtocolCanisterType = #MainerLlm;
                                    owner: Principal = userMainerEntry.ownedBy; // User
                                    associatedCanisterAddress : ?Types.CanisterAddress = ?userMainerEntry.address; // Controller address
                                    associatedCanisterSubnet : Text = userMainerEntry.subnet; // Controller subnet
                                    mainerConfig : Types.MainerConfigurationInput = updatedMainerConfig; // Updated mainer config with new subnetLlm
                                    userMainerEntryCreationTimestamp : Nat64 = userMainerEntry.creationTimestamp; // Controller
                                    userMainerEntryCanisterType : Types.ProtocolCanisterType = userMainerEntry.canisterType; // Controller
                                    cyclesCreateMainerctrlGsMc : Nat = cyclesCreateMainer.cyclesCreateMainerctrlGsMc;
                                    cyclesCreateMainerllmGsMc : Nat = cyclesCreateMainer.cyclesCreateMainerllmGsMc;
                                    cyclesCreateMainerctrlMcMainerctrl : Nat = cyclesCreateMainer.cyclesCreateMainerctrlMcMainerctrl;
                                    cyclesCreateMainerllmMcMainerllm : Nat = cyclesCreateMainer.cyclesCreateMainerllmMcMainerllm;
                                };

                                let cyclesAdded = cyclesCreateMainer.cyclesCreateMainerllmGsMc; 
                                D.print("GameState: setUpMainerLlmCanister - calling Cycles.add for = " # debug_show(cyclesAdded) # " Cycles");
                                Cycles.add<system>(cyclesAdded);
                                
                                D.print("GameState: setUpMainerLlmCanister - calling creatorCanisterActor.createCanister with canisterCreationInput: "# debug_show(canisterCreationInput));
                                // This only creates the LLM canister and returns
                                let result : Types.CanisterCreationResult = await creatorCanisterActor.createCanister(canisterCreationInput);
                                D.print("GameState: setUpMainerLlmCanister - createCanister returned " # debug_show(result) );

                                switch (result) {
                                    case (#Ok(canisterCreationRecord)) {
                                        
                                        // Setup the LLM canister (install code & configurations)
                                        let setupCanisterInput : Types.SetupCanisterInput = {
                                            newCanisterId : Text = canisterCreationRecord.newCanisterId;
                                            subnet : Text = canisterCreationRecord.subnet;
                                            configurationInput : Types.CanisterCreationConfiguration = canisterCreationInput;
                                        };
                                        D.print("GameState: setUpMainerLlmCanister - calling creatorCanisterActor.setupCanister with setupCanisterInput: " # debug_show(setupCanisterInput) );
                                        ignore creatorCanisterActor.setupCanister(setupCanisterInput);

                                        let canisterEntryToAdd : Types.OfficialMainerAgentCanister = {
                                            address : Text = userMainerEntry.address; // Controller 
                                            subnet : Text = userMainerEntry.subnet;
                                            canisterType: Types.ProtocolCanisterType = userMainerEntry.canisterType;
                                            creationTimestamp : Nat64 = userMainerEntry.creationTimestamp;
                                            createdBy : Principal = Principal.fromText(mainerCreatorEntry.address); // mAIner Creator
                                            ownedBy : Principal = userMainerEntry.ownedBy; // User
                                            status : Types.CanisterStatus = #LlmSetupInProgress(#CanisterCreated); //This is status of the controller
                                            mainerConfig : Types.MainerConfigurationInput = updatedMainerConfig; // Updated mainer config with new subnetLlm
                                        };
                                        D.print("GameState: setUpMainerLlmCanister - returning canisterEntryToAdd: " # debug_show(canisterEntryToAdd) );
                                        ignore increaseTotalProtocolCyclesBurnt(CYCLES_BURNT_LLM_CREATION);
                                        let _ = addMainerAgentCanister_(canisterEntryToAdd);
                                        return #Ok(
                                            {
                                            llmCanisterId : Text = canisterCreationRecord.newCanisterId;
                                            controllerCanisterEntry : Types.OfficialMainerAgentCanister = canisterEntryToAdd;
                                            }
                                        );
                                    };
                                    case (_) { return #Err(#FailedOperation); };
                                };            
                            };
                        };
                    };
                };
            };
        };
    };

    // Function for user to add an LLM to an existing mAIner agent
    public shared (msg) func addLlmCanisterToMainer(mainerInfo : Types.OfficialMainerAgentCanister) : async Types.SetUpMainerLlmCanisterResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (PAUSE_PROTOCOL and not Principal.isController(msg.caller)) {
            return #Err(#Other("Protocol is currently paused"));
        };

        // For now, only Controller canisters are allowed to add LLMs to mAIners
        // This is temporary solution to ensure we scale the system appropriately
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        // TODO - Implementation: add payment info to params and verify user payment (for new LLM canister)

        // Sanity checks on mAIner info
        if (not Principal.equal(mainerInfo.ownedBy, msg.caller)) {
            // Only the mAIner owner may call this
            return #Err(#Unauthorized);
        };
        if (mainerInfo.address == "") {
            // The mAIner Controller canister address is needed
            return #Err(#InvalidId);
        };
        switch (mainerInfo.canisterType) {
            case (#MainerAgent(#Own)) {
                // mAIners of type Own may have dedicated LLMs attached
                // continue
            };
            case (#MainerAgent(#ShareService)) {
                // mAIners of type ShareService may have dedicated LLMs attached
                // continue
            };
            case (_) { 
                D.print("GameState: addLlmCanisterToMainer - Unsupported mainerInfo.canisterType: " # debug_show(mainerInfo.canisterType) );
                return #Err(#Other("Unsupported")); 
            }
        };
        switch (mainerInfo.status) {
            // mAIner already has been created and is not currently setting up an LLM
            case (#ControllerCreated) {
                // continue
            };
            case (#LlmSetupFinished) {
                // continue
            };
            case (#Running) {
                // continue
            };
            case (#Paused) {
                // continue
            };
            case (_) { 
                D.print("GameState: addLlmCanisterToMainer - Unsupported mainerInfo.status: " # debug_show(mainerInfo.status) );
                return #Err(#Other("Unsupported")); 
            }
        };

        // Verify existing mAIner entry
        switch (getUserMainerAgents(msg.caller)) {
            case (null) {
                return #Err(#Unauthorized);
            };
            case (?userMainerEntries) {
                switch (List.find<Types.OfficialMainerAgentCanister>(userMainerEntries, func(mainerEntry: Types.OfficialMainerAgentCanister) : Bool { mainerEntry.address == mainerInfo.address } )) {
                    case (null) {
                        return #Err(#InvalidId);
                    };
                    case (?userMainerEntry) {
                        // Sanity checks on userMainerEntry (i.e. address provided is correct and matches entry info)
                        var mainerAgentCanisterType : Types.MainerAgentCanisterType = #Own;
                        switch (userMainerEntry.canisterType) {
                            case (#MainerAgent(#Own)) {
                                mainerAgentCanisterType := #Own;
                                // mAIners of type Own may have dedicated LLMs attached
                                // continue
                            };
                            case (#MainerAgent(#ShareService)) {
                                mainerAgentCanisterType := #ShareService;
                                // mAIners of type ShareService may have dedicated LLMs attached
                                // continue
                            };
                            case (_) { 
                                D.print("GameState: addLlmCanisterToMainer - Unsupported mAIner type: " # debug_show(userMainerEntry.canisterType) );   
                                return #Err(#Other("Unsupported mAIner type: " # debug_show(userMainerEntry.canisterType))); }
                        };
                        // These checks are dangerous.
                        // for example, if something went wrong with setup of LLM before, the status may be set to #LlmSetupInProgress(#CanisterCreated)
                        // and we are not able to add an LLM canister -> the controller is stuck
                        switch (userMainerEntry.status) {
                            // mAIner already has been created and is not currently setting up an LLM
                            case (#ControllerCreated) {
                                // continue
                            };
                            case (#LlmSetupFinished) {
                                // continue
                            };
                            case (#Running) {
                                // continue
                            };
                            case (#Paused) {
                                // continue
                            };
                            case (_) { 
                                D.print("GameState: addLlmCanisterToMainer - Unsupported userMainerEntry.status: " # debug_show(userMainerEntry.status) );
                                return #Err(#Other("Unsupported userMainerEntry.status: " # debug_show(userMainerEntry.status))); }
                        };

                        // ------------------------------------------------------
                        // Update subnet settings for the controller
                        let mainerSubnets = getMainerSubnets(userMainerEntry.mainerConfig.mainerAgentCanisterType); // the subnet where the mAIner Controller will be created
                        let updatedMainerConfig : Types.MainerConfigurationInput = {
                            mainerAgentCanisterType: Types.MainerAgentCanisterType = userMainerEntry.mainerConfig.mainerAgentCanisterType;
                            selectedLLM : ?Types.SelectableMainerLLMs = userMainerEntry.mainerConfig.selectedLLM;
                            cyclesForMainer : Nat = userMainerEntry.mainerConfig.cyclesForMainer; // to be used by the creation process
                            subnetCtrl : Text = userMainerEntry.mainerConfig.subnetCtrl; // the subnet where the mAIner Controller was created - do not modify
                            subnetLlm : Text = mainerSubnets.subnetLlm; // the subnet where the mAIner LLM will be created - Admin sets this prior to calling this function...
                        };

                        // Update status of the controller (usermAInerEntry) to LlmSetupInProgress
                        let temporaryEntry : Types.OfficialMainerAgentCanister = {
                            address : Text = userMainerEntry.address;
                            subnet : Text = userMainerEntry.subnet;
                            canisterType: Types.ProtocolCanisterType = userMainerEntry.canisterType;
                            creationTimestamp : Nat64 = userMainerEntry.creationTimestamp; // for deduplication by putUserMainerAgent
                            createdBy : Principal = userMainerEntry.createdBy;
                            ownedBy : Principal = userMainerEntry.ownedBy;
                            status : Types.CanisterStatus = #LlmSetupInProgress(#CanisterCreated); //This is status of the controller -- createCanister updates status via callback
                            mainerConfig : Types.MainerConfigurationInput = updatedMainerConfig; // field updated with new subnetLlm
                        };
                        switch (putUserMainerAgent(temporaryEntry)) {
                            case (true) {
                                // continue
                            };
                            case (false) { return #Err(#FailedOperation); }
                        };
                        
                        // Forward creation request to mAIner Creator canister
                        switch (getNextMainerCreatorCanisterEntry()) {
                            case (null) {
                                // This should never happen as it indicates there isn't any mAIner Creator canister registered here
                                return #Err(#Unauthorized);
                            };
                            case (?mainerCreatorEntry) {
                                let creatorCanisterActor = actor(mainerCreatorEntry.address): Types.MainerCreator_Actor;

                                let cyclesCreateMainer : Types.CyclesCreateMainer = calculateCyclesCreateMainer(userMainerEntry.mainerConfig.cyclesForMainer, mainerAgentCanisterType);
                                
                                let canisterCreationInput : Types.CanisterCreationConfiguration = {
                                    canisterType : Types.ProtocolCanisterType = #MainerLlm;
                                    owner: Principal = userMainerEntry.ownedBy; // User
                                    associatedCanisterAddress : ?Types.CanisterAddress = ?userMainerEntry.address; // Controller address
                                    associatedCanisterSubnet : Text = userMainerEntry.subnet; // Controller subnet
                                    mainerConfig : Types.MainerConfigurationInput = updatedMainerConfig; // Updated mainer config with new subnetLlm
                                    userMainerEntryCreationTimestamp : Nat64 = userMainerEntry.creationTimestamp; // for deduplication by putUserMainerAgent
                                    userMainerEntryCanisterType : Types.ProtocolCanisterType = userMainerEntry.canisterType;
                                    cyclesCreateMainerctrlGsMc : Nat = cyclesCreateMainer.cyclesCreateMainerctrlGsMc;
                                    cyclesCreateMainerllmGsMc : Nat = cyclesCreateMainer.cyclesCreateMainerllmGsMc;
                                    cyclesCreateMainerctrlMcMainerctrl : Nat = cyclesCreateMainer.cyclesCreateMainerctrlMcMainerctrl;
                                    cyclesCreateMainerllmMcMainerllm : Nat = cyclesCreateMainer.cyclesCreateMainerllmMcMainerllm;
                                };
                                
                                let cyclesAdded = cyclesCreateMainer.cyclesCreateMainerllmGsMc;
                                D.print("GameState: addLlmCanisterToMainer - calling Cycles.add for = " # debug_show(cyclesAdded) # " Cycles");
                                Cycles.add<system>(cyclesAdded);
                                
                                D.print("GameState: addLlmCanisterToMainer - calling creatorCanisterActor.createCanister with canisterCreationInput: " # debug_show(canisterCreationInput));
                                // This only creates the LLM canister and returns
                                let result : Types.CanisterCreationResult = await creatorCanisterActor.createCanister(canisterCreationInput);
                                D.print("GameState: addLlmCanisterToMainer - createCanister returned " # debug_show(result) );

                                switch (result) {
                                    case (#Ok(canisterCreationRecord)) {
                                        
                                        // Setup the LLM canister (install code & configurations)
                                        let setupCanisterInput : Types.SetupCanisterInput = {
                                            newCanisterId : Text = canisterCreationRecord.newCanisterId;
                                            subnet : Text = canisterCreationRecord.subnet;
                                            configurationInput : Types.CanisterCreationConfiguration = canisterCreationInput;
                                        };
                                        D.print("GameState: addLlmCanisterToMainer - calling creatorCanisterActor.setupCanister with setupCanisterInput: " # debug_show(setupCanisterInput) );
                                        ignore creatorCanisterActor.setupCanister(setupCanisterInput);

                                        let canisterEntryToAdd : Types.OfficialMainerAgentCanister = {
                                            address : Text = userMainerEntry.address; // Controller 
                                            subnet : Text = userMainerEntry.subnet;
                                            canisterType: Types.ProtocolCanisterType = userMainerEntry.canisterType;
                                            creationTimestamp : Nat64 = userMainerEntry.creationTimestamp;
                                            createdBy : Principal = Principal.fromText(mainerCreatorEntry.address); // mAIner Creator
                                            ownedBy : Principal = userMainerEntry.ownedBy; // User
                                            status : Types.CanisterStatus = #LlmSetupInProgress(#CanisterCreated); //This is status of the controller
                                            mainerConfig : Types.MainerConfigurationInput = updatedMainerConfig; // Updated mainer config with new subnetLlm
                                        };
                                        D.print("GameState: addLlmCanisterToMainer - returning canisterEntryToAdd: " # debug_show(canisterEntryToAdd) );  
                                        ignore increaseTotalProtocolCyclesBurnt(CYCLES_BURNT_LLM_CREATION);
                                        let _ = addMainerAgentCanister_(canisterEntryToAdd);
                                        return #Ok(
                                            {
                                            llmCanisterId : Text = canisterCreationRecord.newCanisterId;
                                            controllerCanisterEntry : Types.OfficialMainerAgentCanister = canisterEntryToAdd;
                                            }
                                        );
                                    };
                                    case (_) { return #Err(#FailedOperation); };
                                };             
                            };
                        };
                    };
                };
            };
        };
    };

    // Public Function for mAIner Agent Creator canister to add new mAIner agent for user
    public shared (msg) func addMainerAgentCanister(canisterEntryToAdd : Types.OfficialMainerAgentCanister) : async Types.MainerAgentCanisterResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        switch (canisterEntryToAdd.canisterType) {
            case (#MainerAgent(_)) {
                // continue
            };
            case (_) { 
                D.print("GameState: addMainerAgentCanister - Unsupported canisterEntryToAdd.canisterType: " # debug_show(canisterEntryToAdd.canisterType) );
                return #Err(#Other("Unsupported")); 
            }
        };

        // Only official mAIner Agent Creator canisters may call this
        D.print("GameState: addMainerAgentCanister - calling getMAinerCreatorCanister for caller: " # debug_show(Principal.toText(msg.caller)));
        switch (getMainerCreatorCanister(Principal.toText(msg.caller))) {
            case (null) { return #Err(#Unauthorized); };
            case (?mainerCreatorEntry) {
                addMainerAgentCanister_(canisterEntryToAdd);
            };
        };
    };

    // Internal function to to add new mAIner agent for user
    private func addMainerAgentCanister_(canisterEntryToAdd : Types.OfficialMainerAgentCanister) : Types.MainerAgentCanisterResult {
        switch (canisterEntryToAdd.canisterType) {
            case (#MainerAgent(_)) {
                // continue
            };
            case (_) { 
                D.print("GameState: addMainerAgentCanister_ - Unsupported canisterEntryToAdd.canisterType: " # debug_show(canisterEntryToAdd.canisterType) );
                return #Err(#Other("Unsupported")); 
            }
        };
        // The owner of a known mAIner only changes in a sale: the caller may have read the entry before one
        let ownedBy : Principal = switch (getMainerAgentCanister(canisterEntryToAdd.address)) {
            case (?knownEntry) { knownEntry.ownedBy };
            case (null) { canisterEntryToAdd.ownedBy };
        };
        let canisterEntry : Types.OfficialMainerAgentCanister = {
            address : Text = canisterEntryToAdd.address;
            subnet : Text = canisterEntryToAdd.subnet;
            canisterType: Types.ProtocolCanisterType = canisterEntryToAdd.canisterType;
            creationTimestamp : Nat64 = canisterEntryToAdd.creationTimestamp;
            createdBy : Principal = canisterEntryToAdd.createdBy;
            ownedBy : Principal = ownedBy;
            status : Types.CanisterStatus = canisterEntryToAdd.status;
            mainerConfig : Types.MainerConfigurationInput = canisterEntryToAdd.mainerConfig;
        };
        let _ = putUserMainerAgent(canisterEntry);
        let _ = putMainerAgentCanister(canisterEntryToAdd.address, canisterEntry);
        D.print("GameState: addMainerAgentCanister - putMainerAgentCanister for canisterEntry: " # debug_show(canisterEntry) );
        return #Ok(canisterEntry);
    };

    // Testing: admin Function to add new mAIner agent for testing
    public shared (msg) func addMainerAgentCanisterAdmin(canisterEntryToAdd : Types.OfficialMainerAgentCanister) : async Types.MainerAgentCanisterResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        switch (canisterEntryToAdd.canisterType) {
            case (#MainerAgent(_)) {
                // continue
            };
            case (_) { return #Err(#Other("Unsupported")); }
        };
        let canisterEntry : Types.OfficialMainerAgentCanister = {
            address : Text = canisterEntryToAdd.address;
            subnet : Text = canisterEntryToAdd.subnet;
            canisterType: Types.ProtocolCanisterType = canisterEntryToAdd.canisterType;
            creationTimestamp :  Nat64 = canisterEntryToAdd.creationTimestamp;
            createdBy : Principal = canisterEntryToAdd.createdBy;
            ownedBy : Principal = canisterEntryToAdd.ownedBy;
            status : Types.CanisterStatus = canisterEntryToAdd.status;
            mainerConfig : Types.MainerConfigurationInput = canisterEntryToAdd.mainerConfig;
        }; 
        putMainerAgentCanister(canisterEntryToAdd.address, canisterEntry);
    };

    // Function for user to top up cycles of an existing mAIner agent
    public shared (msg) func topUpCyclesForMainerAgent(mainerTopUpInfo : Types.MainerAgentTopUpInput) : async Types.MainerAgentCanisterResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (PAUSE_PROTOCOL and not Principal.isController(msg.caller)) {
            return #Err(#Other("Protocol is currently paused"));
        };
        D.print("GameState: topUpCyclesForMainerAgent - mainerTopUpInfo: "# debug_show(mainerTopUpInfo));

        // Ensure this transaction block hasn't been redeemed yet (no double spending)     
        let transactionToVerify = mainerTopUpInfo.paymentTransactionBlockId;
        switch (checkExistingTransactionBlock(transactionToVerify)) {
            case (false) {
                // new transaction, continue
            };
            case (true) {
                // already redeem transaction
                return #Err(#Other("Already redeemd this transaction block")); // no double spending
            };
        };

        // Sanity checks on provided mAIner info
        let mainerInfo : Types.OfficialMainerAgentCanister = mainerTopUpInfo.mainerAgent;
        if (not Principal.equal(mainerInfo.ownedBy, msg.caller)) {
            // Only the mAIner owner may call this
            return #Err(#Unauthorized);
        };
        if (mainerInfo.address == "") {
            // The mAIner Controller canister address is needed
            return #Err(#InvalidId);
        };
        switch (mainerInfo.canisterType) {
            case (#MainerAgent(_)) {
                // continue
            };
            case (_) { return #Err(#Other("Unsupported")); }
        };

        // Verify existing mAIner entry
        switch (getUserMainerAgents(msg.caller)) {
            case (null) {
                return #Err(#Unauthorized);
            };
            case (?userMainerEntries) {
                switch (List.find<Types.OfficialMainerAgentCanister>(userMainerEntries, func(mainerEntry: Types.OfficialMainerAgentCanister) : Bool { mainerEntry.address == mainerInfo.address } )) {
                    case (null) {
                        return #Err(#InvalidId);
                    };
                    case (?userMainerEntry) {
                        // Sanity checks on userMainerEntry (i.e. address provided is correct and matches entry info)
                        switch (userMainerEntry.canisterType) {
                            case (#MainerAgent(_)) {
                                // continue
                            };
                            case (_) { return #Err(#Other("Unsupported")); }
                        };

                        switch (await processTopUpCyclesForMainer({
                            caller = msg.caller;
                            paymentTransactionBlockId = mainerTopUpInfo.paymentTransactionBlockId;
                            mainerEntry = userMainerEntry;
                            payer = ?msg.caller;
                        })) {
                            case (#Ok(result)) { return #Ok(result.mainerEntry); };
                            case (#Err(err)) { return #Err(err); };
                        };
                    };
                };
            };
        };
    };

    // Ungated top-up: any authenticated caller may top up any mAIner with ICP.
    // Gating is intentionally less restrictive than topUpCyclesForMainerAgent --
    // no ownership check, no owner-scoped lookup. Double-spend protection still
    // applies via checkExistingTransactionBlock + redeemPayment.
    public shared (msg) func topUpCyclesForAnyMainerAgent(mainerTopUpInfo : Types.MainerAgentTopUpByAddressInput) : async Types.TopUpResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (PAUSE_PROTOCOL and not Principal.isController(msg.caller)) {
            return #Err(#Other("Protocol is currently paused"));
        };
        D.print("GameState: topUpCyclesForAnyMainerAgent - mainerTopUpInfo: "# debug_show(mainerTopUpInfo));

        // Ensure this transaction block hasn't been redeemed yet (no double spending)
        let transactionToVerify = mainerTopUpInfo.paymentTransactionBlockId;
        switch (checkExistingTransactionBlock(transactionToVerify)) {
            case (false) {
                // new transaction, continue
            };
            case (true) {
                return #Err(#Other("Already redeemd this transaction block"));
            };
        };

        if (mainerTopUpInfo.mainerAgentAddress == "") {
            return #Err(#InvalidId);
        };

        switch (getMainerAgentCanister(mainerTopUpInfo.mainerAgentAddress)) {
            case (null) {
                return #Err(#InvalidId);
            };
            case (?mainerEntry) {
                switch (mainerEntry.canisterType) {
                    case (#MainerAgent(_)) {
                        // continue
                    };
                    case (_) { return #Err(#Other("Unsupported")); }
                };
                switch (await processTopUpCyclesForMainer({
                    caller = msg.caller;
                    paymentTransactionBlockId = mainerTopUpInfo.paymentTransactionBlockId;
                    mainerEntry;
                    payer = null; // anyone may have paid: the memo names the mAIner
                })) {
                    case (#Ok(result)) {
                        return #Ok({
                            cyclesAdded = result.cyclesAdded;
                            mainerAgentAddress = result.mainerEntry.address;
                        });
                    };
                    case (#Err(err)) { return #Err(err); };
                };
            };
        };
    };

    // Shared post-gate logic for top-up endpoints: verify the ICP payment,
    // redeem it once with redeemPayment, and deliver cycles to the mAIner (with an
    // IC0.deposit_cycles fallback for frozen canisters). The caller is responsible for all gating
    // (anonymous, pause, double-spend, ownership, mAIner lookup, canisterType).
    private func processTopUpCyclesForMainer(input : Types.ProcessTopUpInput) : async Types.Result<Types.ProcessTopUpResult, Types.ApiError> {
        let { caller; paymentTransactionBlockId; mainerEntry } = input;
        // Verify user's payment for this agent via the TransactionBlockId
        var verifiedPayment : Bool = false;
        var amountPaid : Nat = 0;
        let redeemedFor : Types.RedeemedForOptions = #MainerTopUp(mainerEntry.address);
        let creationTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
        let transactionEntryToVerify : Types.RedeemedTransactionBlock = {
            paymentTransactionBlockId : Nat64 = paymentTransactionBlockId;
            creationTimestamp : Nat64 = creationTimestamp;
            redeemedBy : Principal = caller;
            redeemedFor : Types.RedeemedForOptions = redeemedFor;
            amount : Nat = amountPaid; // to be updated
        };
        D.print("GameState: processTopUpCyclesForMainer - transactionEntryToVerify: "# debug_show(transactionEntryToVerify));
        let verificationResponse : Types.VerifyPaymentResult = try {
            await verifyIncomingPayment(transactionEntryToVerify, input.payer);
        } catch (e) {
            return #Err(#Other("Payment verification failed: " # Error.message(e)));
        };
        D.print("GameState: processTopUpCyclesForMainer - verificationResponse: "# debug_show(verificationResponse));
        switch (verificationResponse) {
            case (#Ok(verificationResult)) {
                verifiedPayment := verificationResult.verified;
                amountPaid := verificationResult.amountPaid;
            };
            case (#Err(err)) {
                // Propagate the specific error (e.g. memo-binding mismatch)
                // instead of swallowing it as a generic "Payment verification failed".
                return #Err(err);
            };
        };
        if (not verifiedPayment) {
            return #Err(#Other("Payment couldn't be verified"));
        };
        if (amountPaid < MINIMUM_MAINER_TOPUP_E8S) {
            return #Err(#Other("The payment of " # Nat.toText(amountPaid) # " e8s is below the minimum of " # Nat.toText(MINIMUM_MAINER_TOPUP_E8S) # " e8s for a top-up. The ICP was received but gave no cycles: please ask the funnAI team to complete the top-up"));
        };

        let newTransactionEntry : Types.RedeemedTransactionBlock = {
            paymentTransactionBlockId : Nat64 = paymentTransactionBlockId;
            creationTimestamp : Nat64 = creationTimestamp;
            redeemedBy : Principal = caller;
            redeemedFor : Types.RedeemedForOptions = redeemedFor;
            amount : Nat = amountPaid;
        };
        let handleResponse : Types.HandleIncomingFundsResult = try {
            await* redeemPayment(newTransactionEntry, handleIncomingFunds);
        } catch (e) {
            #Err(#Other("The payment could not be handled: " # Error.message(e)));
        };
        D.print("GameState: processTopUpCyclesForMainer - handleResponse: " # debug_show(handleResponse));
        switch (handleResponse) {
            case (#Err(error)) {
                D.print("GameState: processTopUpCyclesForMainer - handleResponse FailedOperation: " # debug_show(error));
                return #Err(error);
            };
            case (#Ok(handleResult)) {
                D.print("GameState: processTopUpCyclesForMainer - handleResult: " # debug_show(handleResult));
                // Credit mAIner agent with cycles (the user paid for)
                try {
                    let Mainer_Actor : Types.MainerAgentCtrlbCanister = actor (mainerEntry.address);
                    D.print("GameState: processTopUpCyclesForMainer - calling Cycles.add for = " # debug_show(handleResult.cyclesForMainer) # " Cycles");
                    var addCyclesResponse : Types.AddCyclesResult = #Err(#Other("addCycles call didn't work"));
                    try {
                        Cycles.add<system>(handleResult.cyclesForMainer);
                        D.print("GameState: processTopUpCyclesForMainer - calling Mainer_Actor.addCycles");
                        addCyclesResponse := await Mainer_Actor.addCycles();
                    } catch (e) {
                        D.print("GameState: processTopUpCyclesForMainer - Failed to call addCycles on mAIner: " # mainerEntry.address # " " # Error.message(e));
                        // try again below
                    };
                    D.print("GameState: processTopUpCyclesForMainer - addCyclesResponse: " # debug_show(addCyclesResponse));
                    switch (addCyclesResponse) {
                        case (#Err(error)) {
                            D.print("GameState: processTopUpCyclesForMainer - addCyclesResponse error: " # debug_show(error));
                            // mAIner canister might be frozen due to too low cycles, so unfreeze canister by sending some cycles via the system API first
                            let cyclesToUnfreezeMainer = Nat.min(100 * Constants.CYCLES_BILLION, handleResult.cyclesForMainer);
                            Cycles.add<system>(cyclesToUnfreezeMainer);
                            let deposit_cycles_args = { canister_id : Principal = Principal.fromText(mainerEntry.address); };
                            let _ = await IC0.deposit_cycles(deposit_cycles_args);
                            D.print("GameState: processTopUpCyclesForMainer - Sent cycles to mAIner via IC0.deposit_cycles: " # debug_show(deposit_cycles_args));
                            // then send any remaining cycles via the dedicated endpoint
                            if (handleResult.cyclesForMainer > cyclesToUnfreezeMainer) {
                                let remainingCycles = handleResult.cyclesForMainer - cyclesToUnfreezeMainer;
                                D.print("GameState: processTopUpCyclesForMainer - calling addCycles on mAIner with remainingCycles: " # debug_show(remainingCycles));
                                Cycles.add<system>(remainingCycles);
                                addCyclesResponse := await Mainer_Actor.addCycles();
                            } else {
                                // Record successful cycles deposit
                                let sentCyclesResult : Types.AddCyclesRecord = {
                                    added : Bool = true;
                                    amount : Nat = cyclesToUnfreezeMainer;
                                };
                                addCyclesResponse := #Ok(sentCyclesResult);
                            };
                        };
                        case (_) {
                            // continue as addCycles was successful
                        };
                    };
                    switch (addCyclesResponse) {
                        case (#Err(error)) {
                            D.print("GameState: processTopUpCyclesForMainer - addCyclesResponse FailedOperation: " # debug_show(error));
                            return #Err(#FailedOperation);
                        };
                        case (#Ok(addCyclesResult)) {
                            D.print("GameState: processTopUpCyclesForMainer - addCyclesResult: " # debug_show(addCyclesResult));
                            return #Ok({
                                mainerEntry = mainerEntry;
                                cyclesAdded = handleResult.cyclesForMainer;
                            });
                        };
                    };
                } catch (e) {
                    D.print("GameState: processTopUpCyclesForMainer - Failed to credit cycles to mAIner: " # mainerEntry.address # " " # Error.message(e));
                    return #Err(#Other("GameState: processTopUpCyclesForMainer - Failed to credit cycles to mAIner: " # mainerEntry.address # " " # Error.message(e)));
                };
            };
        };
    };

    // Function for admin to complete a user's topup (cycles for an existing mAIner agent)
    public shared (msg) func completeTopUpCyclesForMainerAgentAdmin(mainerTopUpInfo : Types.MainerAgentTopUpInput) : async Types.MainerAgentCanisterResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        D.print("GameState: completeTopUpCyclesForMainerAgentAdmin - mainerTopUpInfo: "# debug_show(mainerTopUpInfo));

        // Ensure this transaction block hasn't been redeemed yet (no double spending)     
        let transactionToVerify = mainerTopUpInfo.paymentTransactionBlockId;
        switch (checkExistingTransactionBlock(transactionToVerify)) {
            case (false) {
                // new transaction, continue
            };
            case (true) {
                // already redeem transaction
                return #Err(#Other("Already redeemd this transaction block")); // no double spending
            };
        };

        // Sanity checks on provided mAIner info
        let mainerInfo : Types.OfficialMainerAgentCanister = mainerTopUpInfo.mainerAgent;
        if (Principal.equal(mainerInfo.ownedBy, msg.caller)) {
            D.print("GameState: completeTopUpCyclesForMainerAgentAdmin - 01 ");
            return #Err(#Unauthorized);
        };
        if (mainerInfo.address == "") {
            // The mAIner Controller canister address is needed
            D.print("GameState: completeTopUpCyclesForMainerAgentAdmin - 02 ");
            return #Err(#InvalidId);
        };
        switch (mainerInfo.canisterType) {
            case (#MainerAgent(_)) {
                // continue
            };
            case (_) { return #Err(#Other("Unsupported")); }
        };

        // Verify existing mAIner entry
        switch (getUserMainerAgents(mainerInfo.ownedBy)) {
            case (null) {
                D.print("GameState: completeTopUpCyclesForMainerAgentAdmin - 03 ");
                return #Err(#Unauthorized);
            };
            case (?userMainerEntries) {
                switch (List.find<Types.OfficialMainerAgentCanister>(userMainerEntries, func(mainerEntry: Types.OfficialMainerAgentCanister) : Bool { mainerEntry.address == mainerInfo.address } )) {
                    case (null) {
                        D.print("GameState: completeTopUpCyclesForMainerAgentAdmin - 04 ");
                        return #Err(#InvalidId);
                    };
                    case (?userMainerEntry) {
                        // Sanity checks on userMainerEntry (i.e. address provided is correct and matches entry info)
                        switch (userMainerEntry.canisterType) {
                            case (#MainerAgent(_)) {
                                // continue
                            };
                            case (_) { return #Err(#Other("Unsupported")); }
                        };

                        // Verify user had paid for this topup via the TransactionBlockId
                        var verifiedPayment : Bool = false;
                        var amountPaid : Nat = 0;
                        let redeemedFor : Types.RedeemedForOptions = #MainerTopUp(userMainerEntry.address);
                        let creationTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
                        let transactionEntryToVerify : Types.RedeemedTransactionBlock = {
                            paymentTransactionBlockId : Nat64 = mainerTopUpInfo.paymentTransactionBlockId;
                            creationTimestamp : Nat64 = creationTimestamp;
                            redeemedBy : Principal = msg.caller;
                            redeemedFor : Types.RedeemedForOptions = redeemedFor;
                            amount : Nat = amountPaid; // to be updated
                        };
                        D.print("GameState: completeTopUpCyclesForMainerAgentAdmin - transactionEntryToVerify: "# debug_show(transactionEntryToVerify));
                        // The owner paid, not the admin who completes the top-up
                        let verificationResponse : Types.VerifyPaymentResult = try {
                            await verifyIncomingPayment(transactionEntryToVerify, ?userMainerEntry.ownedBy);
                        } catch (e) {
                            return #Err(#Other("Payment verification failed: " # Error.message(e)));
                        };
                        D.print("GameState: completeTopUpCyclesForMainerAgentAdmin - verificationResponse: "# debug_show(verificationResponse));
                        switch (verificationResponse) {
                            case (#Ok(verificationResult)) {
                                verifiedPayment := verificationResult.verified;
                                amountPaid := verificationResult.amountPaid;
                            };
                            case (_) {
                                return #Err(#Other("Payment verification failed"));                      
                            };
                        };
                        if (not verifiedPayment) {
                            return #Err(#Other("Payment couldn't be verified"));
                        };

                        let newTransactionEntry : Types.RedeemedTransactionBlock = {
                            paymentTransactionBlockId : Nat64 = mainerTopUpInfo.paymentTransactionBlockId;
                            creationTimestamp : Nat64 = creationTimestamp;
                            redeemedBy : Principal = msg.caller;
                            redeemedFor : Types.RedeemedForOptions = redeemedFor;
                            amount : Nat = amountPaid;
                        };
                        let handleResponse : Types.HandleIncomingFundsResult = try {
                            await* redeemPayment(newTransactionEntry, handleIncomingFunds);
                        } catch (e) {
                            #Err(#Other("The payment could not be handled: " # Error.message(e)));
                        };
                        D.print("GameState: completeTopUpCyclesForMainerAgentAdmin - handleResponse: " # debug_show(handleResponse));
                        switch (handleResponse) {
                            case (#Err(error)) {
                                D.print("GameState: completeTopUpCyclesForMainerAgentAdmin - handleResponse FailedOperation: " # debug_show(error));
                                return #Err(error);
                            };
                            case (#Ok(handleResult)) {
                                D.print("GameState: completeTopUpCyclesForMainerAgentAdmin - handleResult: " # debug_show(handleResult));
                                // Credit mAIner agent with cycles (the user paid for)
                                try {
                                    let Mainer_Actor : Types.MainerAgentCtrlbCanister = actor (userMainerEntry.address);
                                    D.print("GameState: completeTopUpCyclesForMainerAgentAdmin - calling Cycles.add for = " # debug_show(handleResult.cyclesForMainer) # " Cycles");
                                    var addCyclesResponse : Types.AddCyclesResult = #Err(#Other("addCycles call didn't work"));
                                    try {
                                        Cycles.add<system>(handleResult.cyclesForMainer);
                                        D.print("GameState: completeTopUpCyclesForMainerAgentAdmin - calling Mainer_Actor.addCycles");
                                        addCyclesResponse := await Mainer_Actor.addCycles();
                                    } catch (e) {
                                        D.print("GameState: completeTopUpCyclesForMainerAgentAdmin - Failed to call addCycles on mAIner: " # debug_show(mainerTopUpInfo) # Error.message(e));      
                                        // try again below
                                    };
                                    D.print("GameState: completeTopUpCyclesForMainerAgentAdmin - addCyclesResponse: " # debug_show(addCyclesResponse));
                                    switch (addCyclesResponse) {
                                        case (#Err(error)) {
                                            D.print("GameState: completeTopUpCyclesForMainerAgentAdmin - addCyclesResponse error: " # debug_show(error));
                                            // mAIner canister might be frozen due to too low cycles, so unfreeze canister by sending some cycles via the system API first
                                            let cyclesToUnfreezeMainer = Nat.min(100 * Constants.CYCLES_BILLION, handleResult.cyclesForMainer); 
                                            Cycles.add<system>(cyclesToUnfreezeMainer);
                                            let deposit_cycles_args = { canister_id : Principal = Principal.fromText(userMainerEntry.address); };
                                            let _ = await IC0.deposit_cycles(deposit_cycles_args);
                                            D.print("GameState: completeTopUpCyclesForMainerAgentAdmin - Sent cycles to mAIner via IC0.deposit_cycles: " # debug_show(deposit_cycles_args)); 
                                            // then send any remaining cycles via the dedicated endpoint
                                            if (handleResult.cyclesForMainer > cyclesToUnfreezeMainer) {
                                                let remainingCycles = handleResult.cyclesForMainer - cyclesToUnfreezeMainer;
                                                D.print("GameState: completeTopUpCyclesForMainerAgentAdmin - calling addCycles on mAIner with remainingCycles: " # debug_show(remainingCycles));
                                                Cycles.add<system>(remainingCycles);
                                                addCyclesResponse := await Mainer_Actor.addCycles();
                                            } else {
                                                // Record successful cycles deposit
                                                let sentCyclesResult : Types.AddCyclesRecord = {
                                                    added : Bool = true;
                                                    amount : Nat = cyclesToUnfreezeMainer;
                                                };
                                                addCyclesResponse := #Ok(sentCyclesResult);
                                            };
                                        };
                                        case (_) {
                                            // continue as addCycles was successful
                                        };
                                    };
                                    switch (addCyclesResponse) {
                                        case (#Err(error)) {
                                            D.print("GameState: completeTopUpCyclesForMainerAgentAdmin - addCyclesResponse FailedOperation: " # debug_show(error));
                                            return #Err(#FailedOperation);
                                        };
                                        case (#Ok(addCyclesResult)) {
                                            D.print("GameState: completeTopUpCyclesForMainerAgentAdmin - addCyclesResult: " # debug_show(addCyclesResult));
                                            return #Ok(userMainerEntry);
                                        };
                                    };
                                } catch (e) {
                                    D.print("GameState: completeTopUpCyclesForMainerAgentAdmin - Failed to credit cycles to mAIner: " # debug_show(mainerTopUpInfo) # Error.message(e));      
                                    return #Err(#Other("GameState: completeTopUpCyclesForMainerAgentAdmin - Failed to credit cycles to mAIner: " # debug_show(mainerTopUpInfo) # Error.message(e)));
                                };
                            };
                        };                       
                    };
                };
            };
        };
    };

    // Function for user to top up cycles of an existing mAIner agent with FUNNAI
    public shared (msg) func topUpCyclesForMainerAgentWithFunnai(mainerTopUpInfo : Types.MainerAgentTopUpInput) : async Types.MainerAgentCanisterResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (PAUSE_PROTOCOL and not Principal.isController(msg.caller)) {
            return #Err(#Other("Protocol is currently paused"));
        };

        // Only allowed if the Game State's cycles balance is above the set threshold
        let minimumBalance = CYCLES_BALANCE_THRESHOLD_FUNNAI_TOPUPS * 8 / 10; // Allow for a buffer of 20% to avoid blocking concurrent requests
        if (minimumBalance > Cycles.balance()) {
            return #Err(#Other("No topups with FUNNAI are possible currently"));
        };

        // Ensure this transaction block hasn't been redeemed yet (no double spending)     
        let transactionToVerify = mainerTopUpInfo.paymentTransactionBlockId;
        switch (checkExistingFunnaiTransactionBlock(transactionToVerify)) {
            case (false) {
                // new transaction, continue
            };
            case (true) {
                // already redeem transaction
                return #Err(#Other("Already redeemed this transaction block")); // no double spending
            };
        };

        // Sanity checks on provided mAIner info
        let mainerInfo : Types.OfficialMainerAgentCanister = mainerTopUpInfo.mainerAgent;
        if (not Principal.equal(mainerInfo.ownedBy, msg.caller)) {
            // Only the mAIner owner may call this
            return #Err(#Unauthorized);
        };
        if (mainerInfo.address == "") {
            // The mAIner Controller canister address is needed
            return #Err(#InvalidId);
        };
        switch (mainerInfo.canisterType) {
            case (#MainerAgent(_)) {
                // continue
            };
            case (_) { return #Err(#Other("Unsupported")); }
        };

        // Verify existing mAIner entry
        switch (getUserMainerAgents(msg.caller)) {
            case (null) {
                return #Err(#Unauthorized);
            };
            case (?userMainerEntries) {
                switch (List.find<Types.OfficialMainerAgentCanister>(userMainerEntries, func(mainerEntry: Types.OfficialMainerAgentCanister) : Bool { mainerEntry.address == mainerInfo.address } )) {
                    case (null) {
                        return #Err(#InvalidId);
                    };
                    case (?userMainerEntry) {
                        // Sanity checks on userMainerEntry (i.e. address provided is correct and matches entry info)
                        switch (userMainerEntry.canisterType) {
                            case (#MainerAgent(_)) {
                                // continue
                            };
                            case (_) { return #Err(#Other("Unsupported")); }
                        };

                        // Verify user's FUNNAI payment for this topup via the TransactionBlockId
                        var verifiedPayment : Bool = false;
                        var amountPaid : Nat = 0;
                        let redeemedFor : Types.RedeemedForOptions = #MainerTopUp(userMainerEntry.address);
                        let creationTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
                        let transactionEntryToVerify : Types.RedeemedTransactionBlock = {
                            paymentTransactionBlockId : Nat64 = mainerTopUpInfo.paymentTransactionBlockId;
                            creationTimestamp : Nat64 = creationTimestamp;
                            redeemedBy : Principal = msg.caller;
                            redeemedFor : Types.RedeemedForOptions = redeemedFor;
                            amount : Nat = amountPaid; // to be updated
                        };
                        let verificationResponse : Types.VerifyPaymentResult = try {
                            await verifyIncomingFunnaiPayment(transactionEntryToVerify);
                        } catch (e) {
                            return #Err(#Other("Payment verification failed: " # Error.message(e)));
                        };
                        D.print("GameState: topUpCyclesForMainerAgentWithFunnai - verificationResponse: "# debug_show(verificationResponse));
                        switch (verificationResponse) {
                            case (#Ok(verificationResult)) {
                                verifiedPayment := verificationResult.verified;
                                amountPaid := verificationResult.amountPaid;
                            };
                            case (_) {
                                return #Err(#Other("Payment verification failed"));                      
                            };
                        };
                        if (not verifiedPayment) {
                            return #Err(#Other("Payment couldn't be verified"));
                        };

                        let newTransactionEntry : Types.RedeemedTransactionBlock = {
                            paymentTransactionBlockId : Nat64 = mainerTopUpInfo.paymentTransactionBlockId;
                            creationTimestamp : Nat64 = creationTimestamp;
                            redeemedBy : Principal = msg.caller;
                            redeemedFor : Types.RedeemedForOptions = redeemedFor;
                            amount : Nat = amountPaid;
                        };
                        let handleResponse : Types.HandleIncomingFundsResult = handleIncomingFunnai(newTransactionEntry);
                        D.print("GameState: topUpCyclesForMainerAgentWithFunnai - handleResponse: " # debug_show(handleResponse));
                        switch (handleResponse) {
                            case (#Err(error)) {
                                D.print("GameState: topUpCyclesForMainerAgentWithFunnai - handleResponse FailedOperation: " # debug_show(error));
                                return #Err(error);
                            };
                            case (#Ok(handleResult)) {
                                D.print("GameState: topUpCyclesForMainerAgentWithFunnai - handleResult: " # debug_show(handleResult));
                                // Recorded before the cycles leave, and taken back when the mAIner did not accept them
                                if (not putRedeemedFunnaiTransactionBlock(newTransactionEntry)) {
                                    return #Err(#Other("Already redeemed this transaction block")); // no double spending
                                };
                                var areCyclesReturned : Bool = false;
                                // Credit mAIner agent with cycles (the user paid for)
                                try {
                                    let Mainer_Actor : Types.MainerAgentCtrlbCanister = actor (userMainerEntry.address);
                                    D.print("GameState: topUpCyclesForMainerAgentWithFunnai - calling Cycles.add for = " # debug_show(handleResult.cyclesForMainer) # " Cycles");
                                    Cycles.add<system>(handleResult.cyclesForMainer);
                                    
                                    D.print("GameState: topUpCyclesForMainerAgentWithFunnai - calling Mainer_Actor.addCycles");
                                    let addCyclesResponse = await Mainer_Actor.addCycles();
                                    D.print("GameState: topUpCyclesForMainerAgentWithFunnai - addCyclesResponse: " # debug_show(addCyclesResponse));
                                    switch (addCyclesResponse) {
                                        case (#Err(error)) {
                                            D.print("GameState: topUpCyclesForMainerAgentWithFunnai - addCyclesResponse FailedOperation: " # debug_show(error));
                                            areCyclesReturned := true;
                                            return #Err(#FailedOperation);
                                        };
                                        case (#Ok(addCyclesResult)) {
                                            D.print("GameState: topUpCyclesForMainerAgentWithFunnai - addCyclesResult: " # debug_show(addCyclesResult));
                                            return #Ok(userMainerEntry);
                                        };
                                    };
                                } catch (e) {
                                    // addCycles has no await, so a call that fails gives all cycles back
                                    areCyclesReturned := true;
                                    D.print("GameState: topUpCyclesForMainerAgentWithFunnai - Failed to credit cycles to mAIner: " # debug_show(mainerTopUpInfo) # Error.message(e));      
                                    return #Err(#Other("GameState: topUpCyclesForMainerAgentWithFunnai - Failed to credit cycles to mAIner: " # debug_show(mainerTopUpInfo) # Error.message(e)));
                                } finally {
                                    if (areCyclesReturned) {
                                        redeemedFunnaiTransactionBlocksStorage.delete(Nat64.toNat(newTransactionEntry.paymentTransactionBlockId));
                                    };
                                };
                            };
                        };                       
                    };
                };
            };
        };
    };

    // Function for user to get their mAIner agent canisters
    public shared query (msg) func getMainerAgentCanistersForUser() : async Types.MainerAgentCanistersResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };

        switch (getUserMainerAgents(msg.caller)) {
            case (null) { return #Err(#Other("No canisters for this caller")); };
            case (?userCanistersList) {
                return #Ok(List.toArray<Types.OfficialMainerAgentCanister>(userCanistersList));                              
            };
        };
    };

    // Function for admin to get all mAIner agent canisters (from userToMainerAgentsStorage)
    public shared query (msg) func getMainerAgentCanistersAdmin() : async Types.MainerAgentCanistersResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        // Check if caller has AdminQuery permission
        if (not hasAdminRole(msg.caller, #AdminQuery)) {
            return #Err(#Unauthorized);
        };

        return #Ok(getMainerAgents());
    };

    // Function for admin to get all mAIner agent canisters (from mainerAgentCanistersStorage)
    public shared query (msg) func getAllMainerAgentsAdmin() : async Types.MainerAgentCanistersResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        // Check if caller has AdminQuery permission
        if (not hasAdminRole(msg.caller, #AdminQuery)) {
            return #Err(#Unauthorized);
        };

        return #Ok(Iter.toArray<Types.OfficialMainerAgentCanister>(mainerAgentCanistersStorage.vals()));
    };

    public shared query (msg) func getMainerAgentCanistersForUserAdmin(user : Text) : async Types.MainerAgentCanistersResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        switch (getUserMainerAgents(Principal.fromText(user))) {
            case (null) { return #Err(#Other("No canisters for this user")); };
            case (?userCanistersList) {
                return #Ok(List.toArray<Types.OfficialMainerAgentCanister>(userCanistersList));                              
            };
        };
    };

    public shared query (msg) func getNumMainerAgentCanistersForUserAdmin(user : Text) : async Types.NatResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        switch (getUserMainerAgents(Principal.fromText(user))) {
            case (null) { return #Err(#Other("No canisters for this user")); };
            case (?userCanistersList) {
                return #Ok(List.size<Types.OfficialMainerAgentCanister>(userCanistersList));                              
            };
        };
    };

    public shared query (msg) func getNumberMainerAgentsAdmin(checkInput : Types.CheckMainerLimit) : async Types.NatResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        let result = getNumberMainerAgents(checkInput.mainerType);
        return #Ok(result);
    };

    // Function to retrieve info on a mAIner agent canister
    public shared query (msg) func getMainerAgentCanisterInfo(canisterEntryToRetrieve : Types.CanisterRetrieveInput) : async Types.MainerAgentCanisterResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };

        switch (getMainerAgentCanister(canisterEntryToRetrieve.address)) {
            case (null) { return #Err(#Unauthorized); };
            case (?mainerAgentEntry) {
                if (Principal.isController(msg.caller)) {
                    return #Ok(mainerAgentEntry);
                } else if (msg.caller == mainerAgentEntry.ownedBy or msg.caller == mainerAgentEntry.createdBy) {
                    return #Ok(mainerAgentEntry);
                } else {
                    return #Err(#Unauthorized);
                };                               
            };
        };
    };

    // Function for a mAIner agent canister to verify that a user owns it.
    //
    // The mAIner is identified by msg.caller, NOT by a parameter, so a canister can
    // only ever ask about itself. That makes the answer unspoofable and means the
    // call leaks nothing about other mAIners.
    //
    // Deliberately NOT admin gated: the caller is a mAIner canister, which is
    // neither a controller of GameState nor a role holder on it, so an #AdminQuery
    // gate would reject the very caller this exists to serve. A caller that is not
    // a registered mAIner agent canister simply gets false.
    public shared query (msg) func isCallerMainerOwnedBy(user : Principal) : async Bool {
        if (Principal.isAnonymous(msg.caller)) {
            return false;
        };
        if (Principal.isAnonymous(user)) {
            return false;
        };

        switch (getMainerAgentCanister(Principal.toText(msg.caller))) {
            case (null) { return false; };
            case (?mainerAgentEntry) {
                return Principal.equal(mainerAgentEntry.ownedBy, user);
            };
        };
    };

    // Function for mAIner agent canister to retrieve a random open challenge
    public shared (msg) func getRandomOpenChallenge() : async Types.ChallengeResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (PAUSE_PROTOCOL) {
            return #Err(#Other("Protocol is currently paused"));
        };
        // Only official mAIner agent canisters may call this
        switch (getMainerAgentCanister(Principal.toText(msg.caller))) {
            case (null) { return #Err(#Unauthorized); };
            case (?mainerAgentEntry) {
                // Do we already have enough open responses?
                if (openSubmissionsQueue.size() >= THRESHOLD_MAX_OPEN_SUBMISSIONS) {
                    return #Err(#Other("We have a judging backlog & currently do not distribute open challenges to mAIners."));
                };
                let challengeResult : ?Types.Challenge = await getRoundRobinChallenge(#Open);
                switch (challengeResult) {
                    case (?challenge) {
                        return #Ok(challenge);                
                    };
                    case (_) { return #Err(#FailedOperation); };
                };             
            };
        };
    };

    // Function for mAIner agent canister to submit a response to an open challenge
    public shared (msg) func submitChallengeResponse(challengeResponseSubmissionInput : Types.ChallengeResponseSubmissionInput) : async Types.ChallengeResponseSubmissionMetadataResult {
        D.print("GameState: submitChallengeResponse - entered");
        if (Principal.isAnonymous(msg.caller)) {
            let _cyclesKeptForFailedSubmission = Cycles.accept<system>(cyclesFailedSubmissionCut);
            D.print("GameState: submitChallengeResponse - 01 - kept cycles for failed submission: " # debug_show(_cyclesKeptForFailedSubmission) # " from caller " # Principal.toText(msg.caller));
            return #Err(#Unauthorized);
        };
        if (PAUSE_PROTOCOL) {
            return #Err(#Other("Protocol is currently paused"));
        };
        // Only official mAIner agent canisters may call this
        switch (getMainerAgentCanister(Principal.toText(msg.caller))) {
            case (null) {
                let _cyclesKeptForFailedSubmission = Cycles.accept<system>(cyclesFailedSubmissionCut);
                D.print("GameState: submitChallengeResponse - 03- kept cycles for failed submission: " # debug_show(_cyclesKeptForFailedSubmission) # " from caller " # Principal.toText(msg.caller));
                return #Err(#Unauthorized);
            };
            case (?_mainerAgentEntry) {
                // Check that submission record looks correct
                if (challengeResponseSubmissionInput.submittedBy != msg.caller) {
                    let _cyclesKeptForFailedSubmission = Cycles.accept<system>(cyclesFailedSubmissionCut);
                    D.print("GameState: submitChallengeResponse - 04 - kept cycles for failed submission: " # debug_show(_cyclesKeptForFailedSubmission) # " from caller " # Principal.toText(msg.caller));
                    return #Err(#Unauthorized);
                };

                // Verify that the mAIner is running the official wasm code (untampered)
                // Retrieve mAIner agent canister's info
                D.print("GameState: submitChallengeResponse - Verify agent canister's wasm module hash#####################################################################################################################################################################################");
                try {
                    // TODO: Because the IC0.canister_info call takes 30 seconds to complete, we are hardcoding the wasmHash instead
                    //       This must be fixed.
                    //
                    // let agentCanisterInfo = await IC0.canister_info({
                    //     canister_id = challengeResponseSubmissionInput.submittedBy;
                    //     num_requested_changes = ?0;
                    // });
                    // Hardcoding the agentCanisterInfo
                    D.print("GameState: submitChallengeResponse - PATCH: hardcoding the agent canister wasmHash");
                    let agentCanisterInfo = {
                        controllers : [Principal] = [];
                        module_hash : ?Blob = ?officialMainerAgentCanisterWasmHashRecord.wasmHash;
                        //recent_changes : [change] = [];
                        total_num_changes : Nat64 = 1;
                    };
                    // Verify agent canister's wasm module hash
                    switch (agentCanisterInfo.module_hash) {
                        case (null) {
                            let _cyclesKeptForFailedSubmission = Cycles.accept<system>(cyclesFailedSubmissionCut);
                            D.print("GameState: submitChallengeResponse - 05 - kept cycles for failed submission: " # debug_show(_cyclesKeptForFailedSubmission) # " from caller " # Principal.toText(msg.caller));
                            D.print("GameState: submitChallengeResponse - mAIner module hash is null: " # debug_show(agentCanisterInfo)); 
                            // TODO - Design: further measurements?
                            return #Err(#Unauthorized);
                        };
                        case (?agentModuleHash) {
                            if (Blob.equal(agentModuleHash, officialMainerAgentCanisterWasmHashRecord.wasmHash)) {
                                D.print("GameState: testMainerCodeIntegrityAdmin - mAIner module hash is correct - agentCanisterInfo with official module hash: " # debug_show(agentCanisterInfo));
                                // continue as check passed
                            } else {
                                let _cyclesKeptForFailedSubmission = Cycles.accept<system>(cyclesFailedSubmissionCut);
                                D.print("GameState: submitChallengeResponse - 06 - kept cycles for failed submission: " # debug_show(_cyclesKeptForFailedSubmission) # " from caller " # Principal.toText(msg.caller));
                                D.print("GameState: submitChallengeResponse - mAIner module hash is wrong : " # debug_show(agentCanisterInfo) # " - expected wasm hash = " # debug_show(officialMainerAgentCanisterWasmHash));
                                 
                                // TODO - Design: further measurements?
                                return #Err(#Unauthorized);
                            };
                        };
                    };
                } catch (e) {
                    let _cyclesKeptForFailedSubmission = Cycles.accept<system>(cyclesFailedSubmissionCut);
                    D.print("GameState: submitChallengeResponse - 07 - kept cycles for failed submission: " # debug_show(_cyclesKeptForFailedSubmission) # " from caller " # Principal.toText(msg.caller));
                    D.print("GameState: submitChallengeResponse - Failed to retrieve info for mAIner: " # debug_show(challengeResponseSubmissionInput) # Error.message(e));      
                    return #Err(#Other("GameState: testMainerCodeIntegrityAdmin - Failed to retrieve info for mAIner: " # debug_show(challengeResponseSubmissionInput) # Error.message(e)));
                };

                // Verify that challenge is open
                // Verify the cyclesSubmitResponse for this Challenge
                switch (getOpenChallenge(challengeResponseSubmissionInput.challengeId)) {
                    case (null) { 
                        let _cyclesKeptForFailedSubmission = Cycles.accept<system>(cyclesFailedSubmissionCut);
                        D.print("GameState: submitChallengeResponse - 08 - kept cycles for failed submission: " # debug_show(_cyclesKeptForFailedSubmission) # " from caller " # Principal.toText(msg.caller));
                        D.print("GameState: submitChallengeResponse - Submission already closed for challengeId: " # challengeResponseSubmissionInput.challengeId);
                        return #Err(#InvalidId);
                    };
                    case (?challengeEntry) {
                        // Verify that submission is charged with sufficient cycles for this Challenge
                        D.print("GameState: submitChallengeResponse - challengeEntry.cyclesSubmitResponse: " # debug_show(challengeEntry.cyclesSubmitResponse) # " Cycles");
                        D.print("GameState: submitChallengeResponse - Cycles available: " # debug_show(Cycles.available()));

                        if (Cycles.available() < challengeEntry.cyclesSubmitResponse) {
                            let _cyclesKeptForFailedSubmission = Cycles.accept<system>(cyclesFailedSubmissionCut);
                            D.print("GameState: submitChallengeResponse - 09- kept cycles for failed submission: " # debug_show(_cyclesKeptForFailedSubmission) # " from caller " # Principal.toText(msg.caller));
                            D.print("GameState: submitChallengeResponse - not sufficient cycles sent: " # debug_show(Cycles.available()));
                            D.print("GameState: submitChallengeResponse - cycles required : " # debug_show(challengeEntry.cyclesSubmitResponse));
                            return #Err(#InsuffientCycles(challengeEntry.cyclesSubmitResponse));                    
                        };

                        // Accept cycles for submission (submission fee plus any outstanding fees, e.g. cuts from unofficial top ups for Protocol's operational expenses)
                        let cyclesAcceptedForSubmission = Cycles.accept<system>(Cycles.available());
                        D.print("GameState: submitChallengeResponse - Accepted cycles for successful submission: " # debug_show(cyclesAcceptedForSubmission) # " from caller " # Principal.toText(msg.caller));
                        if (cyclesAcceptedForSubmission < challengeEntry.cyclesSubmitResponse) {
                            // Sanity check: At this point, this should never fail
                            D.print("GameState: submitChallengeResponse - 10 - not sufficient cycles sent.");
                            return #Err(#Unauthorized);                    
                        };

                        // Store the submission
                        let timestampNow : Nat = Int.abs(Time.now());
                        let submittedTimestamp : Nat64 = Nat64.fromNat(timestampNow);
                        submissionIdCounter += 1;
                        let submissionId : Text = challengeResponseSubmissionInput.challengeId # "-" # Principal.toText(msg.caller) # "-" # Nat.toText(timestampNow) # "-" # Nat.toText(submissionIdCounter); // ensure a unique id that holds up against race conditions without the random util (challengeId-mainerPrincipal-timestamp-counter)
                        let submissionAdded : Types.ChallengeResponseSubmission = {
                            challengeTopic : Text = challengeResponseSubmissionInput.challengeTopic;
                            challengeTopicId : Text = challengeResponseSubmissionInput.challengeTopicId;
                            challengeTopicCreationTimestamp : Nat64 = challengeResponseSubmissionInput.challengeTopicCreationTimestamp;
                            challengeTopicStatus : Types.ChallengeTopicStatus = challengeResponseSubmissionInput.challengeTopicStatus;
                            cyclesGenerateChallengeGsChctrl : Nat = challengeResponseSubmissionInput.cyclesGenerateChallengeGsChctrl;
                            cyclesGenerateChallengeChctrlChllm : Nat = challengeResponseSubmissionInput.cyclesGenerateChallengeChctrlChllm;
                            challengeQuestion : Text = challengeResponseSubmissionInput.challengeQuestion;
                            challengeQuestionSeed : Nat32 = challengeResponseSubmissionInput.challengeQuestionSeed;
                            mainerPromptId : Text = challengeResponseSubmissionInput.mainerPromptId;
                            mainerMaxContinueLoopCount : Nat = challengeResponseSubmissionInput.mainerMaxContinueLoopCount;
                            mainerNumTokens : Nat64 = challengeResponseSubmissionInput.mainerNumTokens;
                            mainerTemp : Float = challengeResponseSubmissionInput.mainerTemp;
                            judgePromptId : Text = challengeResponseSubmissionInput.judgePromptId;
                            challengeId : Text = challengeResponseSubmissionInput.challengeId;
                            challengeCreationTimestamp : Nat64 = challengeResponseSubmissionInput.challengeCreationTimestamp;
                            challengeCreatedBy : Types.CanisterAddress = challengeResponseSubmissionInput.challengeCreatedBy;
                            challengeStatus : Types.ChallengeStatus = challengeResponseSubmissionInput.challengeStatus;
                            challengeClosedTimestamp : ?Nat64 = challengeResponseSubmissionInput.challengeClosedTimestamp;
                            cyclesSubmitResponse : Nat = challengeResponseSubmissionInput.cyclesSubmitResponse;
                            protocolOperationFeesCut : Nat = challengeResponseSubmissionInput.protocolOperationFeesCut;
                            cyclesGenerateResponseSactrlSsctrl : Nat = challengeResponseSubmissionInput.cyclesGenerateResponseSactrlSsctrl;
                            cyclesGenerateResponseSsctrlGs : Nat = challengeResponseSubmissionInput.cyclesGenerateResponseSsctrlGs;
                            cyclesGenerateResponseSsctrlSsllm : Nat = challengeResponseSubmissionInput.cyclesGenerateResponseSsctrlSsllm;
                            cyclesGenerateResponseOwnctrlGs : Nat = challengeResponseSubmissionInput.cyclesGenerateResponseOwnctrlGs;
                            cyclesGenerateResponseOwnctrlOwnllmLOW : Nat = challengeResponseSubmissionInput.cyclesGenerateResponseOwnctrlOwnllmLOW;
                            cyclesGenerateResponseOwnctrlOwnllmMEDIUM : Nat = challengeResponseSubmissionInput.cyclesGenerateResponseOwnctrlOwnllmMEDIUM;
                            cyclesGenerateResponseOwnctrlOwnllmHIGH : Nat = challengeResponseSubmissionInput.cyclesGenerateResponseOwnctrlOwnllmHIGH;
                            challengeQueuedId : Text = challengeResponseSubmissionInput.challengeQueuedId;
                            challengeQueuedBy : Principal = challengeResponseSubmissionInput.challengeQueuedBy;
                            challengeQueuedTo : Principal = challengeResponseSubmissionInput.challengeQueuedTo;
                            challengeQueuedTimestamp : Nat64 = challengeResponseSubmissionInput.challengeQueuedTimestamp;
                            challengeAnswer : Text = challengeResponseSubmissionInput.challengeAnswer;
                            challengeAnswerSeed : Nat32 = challengeResponseSubmissionInput.challengeAnswerSeed;
                            submittedBy : Principal = challengeResponseSubmissionInput.submittedBy;
                            submissionId : Text = submissionId;
                            submittedTimestamp : Nat64 = submittedTimestamp;
                            submissionStatus: Types.ChallengeResponseSubmissionStatus = #Submitted;
                            cyclesGenerateScoreGsJuctrl : Nat = cyclesGenerateScoreGsJuctrl;
                            cyclesGenerateScoreJuctrlJullm : Nat = cyclesGenerateScoreJuctrlJullm;
                        };

                        D.print("GameState: submitChallengeResponse - Storing successful submission with submissionId: " # debug_show(submissionId) # " for caller " # Principal.toText(msg.caller));
                        let putResult = putSubmission(submissionId, submissionAdded);
                        let submissionMetada : Types.ChallengeResponseSubmissionMetadata = {
                            submissionId : Text = submissionId;
                            submittedTimestamp : Nat64 = submissionAdded.submittedTimestamp;
                            submissionStatus: Types.ChallengeResponseSubmissionStatus = submissionAdded.submissionStatus;
                            cyclesGenerateScoreGsJuctrl : Nat = cyclesGenerateScoreGsJuctrl;
                            cyclesGenerateScoreJuctrlJullm : Nat = cyclesGenerateScoreJuctrlJullm;
                        };
                        D.print("GameState: submitChallengeResponse - submitted! response for challengeId: " # challengeResponseSubmissionInput.challengeId # " for caller " # Principal.toText(msg.caller)) ;
                        ignore increaseTotalProtocolCyclesBurnt(CYCLES_BURNT_RESPONSE_GENERATION);
                        return #Ok(submissionMetada);       
                    };
                };    
            };
        };
    };

    // Functions for Admin to retrieve submissions
    public shared query (msg) func getSubmissionsAdmin() : async Types.ChallengeResponseSubmissionsResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let submissions : [Types.ChallengeResponseSubmission] = getSubmissions();
        return #Ok(submissions);
    };

    public shared query (msg) func getNumSubmissionsAdmin() : async Types.NatResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let submissions : [Types.ChallengeResponseSubmission] = getSubmissions();
        return #Ok(submissions.size());
    };

    // Function for Judge canister to retrieve the next submission to score
    public shared (msg) func getNextSubmissionToJudge() : async Types.ChallengeResponseSubmissionWithQueueStatusResult {
        D.print("GameState: getNextSubmissionToJudge - entered");
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (PAUSE_PROTOCOL) {
            return #Err(#Other("Protocol is currently paused"));
        };
        // Only official Judge canisters may call this
        switch (getJudgeCanister(Principal.toText(msg.caller))) {
            case (null) { 
                D.print("GameState: getNextSubmissionToJudge - 01");
                return #Err(#Unauthorized); 
            };
            case (?_judgeEntry) {
                // Process submissions from the queue in FIFO order
                // Always check the first element (index 0) since we remove invalid ones
                while (openSubmissionsQueue.size() > 0) {
                    let submissionId = openSubmissionsQueue.get(0);
                    
                    switch (getSubmission(submissionId)) {
                        case (null) {
                            // Submission doesn't exist, remove from queue and continue
                            ignore openSubmissionsQueue.remove(0);
                            D.print("GameState: getNextSubmissionToJudge - Removed non-existent submission " # submissionId # " from queue");
                        };
                        case (?submission) {
                            // Verify submission is still #Submitted and challenge is still open
                            if (submission.submissionStatus == #Submitted and verifyChallenge(#Open, submission.challengeId)) {
                                // Found valid submission to judge
                                D.print("GameState: getNextSubmissionToJudge - found a submission to judge: " # submissionId);
                                
                                // First send cycles to the Judge to pay for the score generation
                                let cyclesAdded = submission.cyclesGenerateScoreGsJuctrl;
                                D.print("GameState: getNextSubmissionToJudge - calling Cycles.add for = " # debug_show(cyclesAdded) # " Cycles");
                                Cycles.add<system>(cyclesAdded);
                                try {
                                    let deposit_cycles_args = { canister_id : Principal = msg.caller; };
                                    let _ = ignore IC0.deposit_cycles(deposit_cycles_args);

                                    D.print("GameState: getNextSubmissionToJudge - Successfully deposited (via ignore) " # debug_show(cyclesAdded) # " cycles to Judge canister " # Principal.toText(msg.caller) );

                                } catch (e) {
                                    D.print("GameState: getNextSubmissionToJudge - Failed to deposit " # debug_show(cyclesAdded) # " cycles to Judge canister " # Principal.toText(msg.caller));
                                    D.print("GameState: getNextSubmissionToJudge - Failed to deposit error is" # Error.message(e));

                                    return #Err(#FailedOperation);
                                };  

                                // (-) Change submissionStatus to #Judging
                                // (-) Return it to the Judge
                                let updatedSubmission : Types.ChallengeResponseSubmission = {
                                    challengeTopic : Text = submission.challengeTopic;
                                    challengeTopicId : Text = submission.challengeTopicId;
                                    challengeTopicCreationTimestamp : Nat64 = submission.challengeTopicCreationTimestamp;
                                    challengeTopicStatus : Types.ChallengeTopicStatus = submission.challengeTopicStatus;
                                    cyclesGenerateChallengeGsChctrl : Nat = submission.cyclesGenerateChallengeGsChctrl;
                                    cyclesGenerateChallengeChctrlChllm : Nat = submission.cyclesGenerateChallengeChctrlChllm;
                                    challengeQuestion : Text = submission.challengeQuestion;
                                    challengeQuestionSeed : Nat32 = submission.challengeQuestionSeed;
                                    mainerPromptId : Text = submission.mainerPromptId;
                                    mainerMaxContinueLoopCount : Nat = submission.mainerMaxContinueLoopCount;
                                    mainerNumTokens : Nat64 = submission.mainerNumTokens;
                                    mainerTemp : Float = submission.mainerTemp;
                                    judgePromptId : Text = submission.judgePromptId;
                                    challengeId : Text = submission.challengeId;
                                    challengeCreationTimestamp : Nat64 = submission.challengeCreationTimestamp;
                                    challengeCreatedBy : Types.CanisterAddress = submission.challengeCreatedBy;
                                    challengeStatus : Types.ChallengeStatus = submission.challengeStatus;
                                    challengeClosedTimestamp : ?Nat64 = submission.challengeClosedTimestamp;
                                    cyclesSubmitResponse : Nat = submission.cyclesSubmitResponse;
                                    protocolOperationFeesCut : Nat = submission.protocolOperationFeesCut;
                                    cyclesGenerateResponseSactrlSsctrl : Nat = submission.cyclesGenerateResponseSactrlSsctrl;
                                    cyclesGenerateResponseSsctrlGs : Nat = submission.cyclesGenerateResponseSsctrlGs;
                                    cyclesGenerateResponseSsctrlSsllm : Nat = submission.cyclesGenerateResponseSsctrlSsllm;
                                    cyclesGenerateResponseOwnctrlGs : Nat = submission.cyclesGenerateResponseOwnctrlGs;
                                    cyclesGenerateResponseOwnctrlOwnllmLOW : Nat = submission.cyclesGenerateResponseOwnctrlOwnllmLOW;
                                    cyclesGenerateResponseOwnctrlOwnllmMEDIUM : Nat = submission.cyclesGenerateResponseOwnctrlOwnllmMEDIUM;
                                    cyclesGenerateResponseOwnctrlOwnllmHIGH : Nat = submission.cyclesGenerateResponseOwnctrlOwnllmHIGH;
                                    challengeQueuedId : Text = submission.challengeQueuedId;
                                    challengeQueuedBy : Principal = submission.challengeQueuedBy;
                                    challengeQueuedTo : Principal = submission.challengeQueuedTo;
                                    challengeQueuedTimestamp : Nat64 = submission.challengeQueuedTimestamp;
                                    challengeAnswer : Text = submission.challengeAnswer;
                                    challengeAnswerSeed : Nat32 = submission.challengeAnswerSeed;
                                    submittedBy : Principal = submission.submittedBy;
                                    submissionId : Text = submission.submissionId;
                                    submittedTimestamp : Nat64 = submission.submittedTimestamp;
                                    submissionStatus: Types.ChallengeResponseSubmissionStatus = #Judging;
                                    cyclesGenerateScoreGsJuctrl : Nat = submission.cyclesGenerateScoreGsJuctrl;
                                    cyclesGenerateScoreJuctrlJullm : Nat = submission.cyclesGenerateScoreJuctrlJullm;
                                };
                                D.print("GameState: getNextSubmissionToJudge - Returning submissionId " # submissionId # " to Judge canister " # Principal.toText(msg.caller));
                                submissionsStorage.put(submissionId, updatedSubmission);
                                
                                // Remove from queue only after successful processing
                                ignore openSubmissionsQueue.remove(0);
                                
                                // Return submission with remaining queue size
                                let result : Types.ChallengeResponseSubmissionWithQueueStatus = {
                                    submission = updatedSubmission;
                                    remainingInQueue = openSubmissionsQueue.size();
                                };
                                
                                return #Ok(result);
                            } else {
                                // Submission is not eligible (already being judged or challenge closed)
                                // Remove from queue and continue
                                ignore openSubmissionsQueue.remove(0);
                                D.print("GameState: getNextSubmissionToJudge - Removed ineligible submission " # submissionId # " from queue (status: " # debug_show(submission.submissionStatus) # ")");
                            };
                        };
                    };
                };
                
                D.print("GameState: getNextSubmissionToJudge - There are no submissions for open challenges to judge");
                return #Err(#Other("There are no submissions to judge"));
            };
        };
    };

    // Rewards that the token ledger has not confirmed. Each is recorded before it is sent, and removed once it is paid.
    var unpaidRewardsStable : [(Nat, Types.UnpaidReward)] = [];
    transient var unpaidRewards : HashMap.HashMap<Nat, Types.UnpaidReward> = HashMap.HashMap(0, Nat.equal, Hash.hash);
    var rewardCounter : Nat = 0;
    transient let rewardsInFlight : HashMap.HashMap<Nat, ()> = HashMap.HashMap(0, Nat.equal, Hash.hash);
    // The ledger recognises a repeated transfer for 24 hours; an hour of margin for clocks and slow calls
    transient let REWARD_RESEND_WINDOW_NS : Nat64 = 23 * 3_600_000_000_000;
    // The canister has at most 500 open calls to itself or to the ledger
    transient let MAX_REWARD_RETRIES : Nat = 100;
    transient let MAX_LISTED_REWARDS : Nat = 2_000;

    private func recordReward(challengeId : Text, participantEntry : Types.ChallengeParticipantEntry) : Nat {
        rewardCounter += 1;
        unpaidRewards.put(rewardCounter, {
            id = rewardCounter;
            challengeId;
            submissionId = participantEntry.submissionId;
            owner = participantEntry.ownedBy;
            amount = participantEntry.reward.amount;
            recordedAt = Nat64.fromNat(Int.abs(Time.now()));
            sentAt = null;
            lastError = "";
        });
        return rewardCounter;
    };

    private func canSendReward(reward : Types.UnpaidReward) : Bool {
        if (rewardsInFlight.get(reward.id) != null) {
            return false;
        };
        switch (reward.sentAt) {
            case (null) { true };
            case (?sentAt) { Nat64.fromNat(Int.abs(Time.now())) < sentAt + REWARD_RESEND_WINDOW_NS };
        };
    };

    // Mint a recorded reward. A reward that may have been paid is only sent again as the very same transfer:
    // the ledger then refuses it as a duplicate if the first one went through.
    private func sendReward(id : Nat) : async () {
        let reward : Types.UnpaidReward = switch (unpaidRewards.get(id)) {
            case (null) { return; };
            case (?entry) { entry };
        };
        if (not canSendReward(reward)) {
            return;
        };
        let sentAt : Nat64 = switch (reward.sentAt) {
            case (null) { Nat64.fromNat(Int.abs(Time.now())) };
            case (?time) { time };
        };
        let TokenLedger_Actor : TokenLedger.TOKEN_LEDGER = actor (TOKEN_LEDGER_CANISTER_ID);
        let transferArg : TokenLedger.TransferArg = {
            from_subaccount = null;
            to = { owner = reward.owner; subaccount = null };
            amount = reward.amount;
            fee = null;
            memo = ?Text.encodeUtf8("reward " # Nat.toText(id));
            created_at_time = ?sentAt;
        };
        rewardsInFlight.put(id, ());
        unpaidRewards.put(id, { reward with sentAt = ?sentAt; lastError = "No answer from the ledger yet" });
        try {
            switch (await* transferOnce(func() : async* TokenLedger.Result_3 { await TokenLedger_Actor.icrc1_transfer(transferArg) })) {
                case (#Done(_)) { unpaidRewards.delete(id); };
                // This attempt paid nothing. An earlier one still may have: reward.sentAt says so.
                case (#Refused(error)) { unpaidRewards.put(id, { reward with lastError = error }); };
                case (#Unknown(error)) { unpaidRewards.put(id, { reward with sentAt = ?sentAt; lastError = error }); };
            };
        } catch (e) {
            unpaidRewards.put(id, { reward with sentAt = ?sentAt; lastError = Error.message(e) });
        } finally {
            rewardsInFlight.delete(id);
        };
    };

    // Returns how many it started. The rest stays recorded.
    private func startRewards(ids : [Nat]) : async* Nat {
        var started : Nat = 0;
        try {
            for (id in ids.vals()) {
                ignore sendReward(id);
                started += 1;
            };
        } catch (e) {
            D.print("GameState: startRewards - " # Error.message(e));
        };
        return started;
    };

    private func compareRewards(a : Types.UnpaidReward, b : Types.UnpaidReward) : Order.Order {
        Nat.compare(a.id, b.id);
    };

    private func getRewardsToRetry() : [Nat] {
        let rewards = Array.sort(Array.filter(Iter.toArray(unpaidRewards.vals()), canSendReward), compareRewards);
        return Array.map<Types.UnpaidReward, Nat>(Array.take(rewards, MAX_REWARD_RETRIES), func(r) { r.id });
    };

    public query (msg) func getUnpaidRewardsAdmin() : async Types.UnpaidRewardsResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let rewards = Array.sort(Iter.toArray(unpaidRewards.vals()), compareRewards);
        return #Ok({ total = rewards.size(); rewards = Array.take(rewards, MAX_LISTED_REWARDS) });
    };

    // Also happens each time a challenge closes. Rewards that may have been paid more than 23 hours ago are left out.
    public shared (msg) func sendUnpaidRewardsAdmin() : async Types.NatResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        try {
            return #Ok(await* startRewards(getRewardsToRetry()));
        } catch (e) {
            return #Err(#Other(Error.message(e)));
        };
    };

    // For rewards that sendUnpaidRewardsAdmin can't settle, after a look at the ledger. Changes all of them or none.
    public shared (msg) func resolveUnpaidRewardsAdmin(input : Types.ResolveUnpaidRewardsInput) : async Types.AuthRecordResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        for (id in input.ids.vals()) {
            switch (unpaidRewards.get(id)) {
                case (null) { return #Err(#Other("There is no unpaid reward " # Nat.toText(id))); };
                case (?reward) {
                    if (rewardsInFlight.get(id) != null) {
                        return #Err(#Other("Reward " # Nat.toText(id) # " is being sent right now"));
                    };
                    if (not input.isPaid and reward.sentAt != null and canSendReward(reward)) {
                        return #Err(#Other("Reward " # Nat.toText(id) # " can still be sent safely with sendUnpaidRewardsAdmin"));
                    };
                };
            };
        };
        for (id in input.ids.vals()) {
            switch (unpaidRewards.get(id)) {
                case (null) {}; // given twice
                case (?reward) {
                    if (input.isPaid) {
                        putClosedPayout(#Reward(reward), msg.caller, input.note);
                        unpaidRewards.delete(id);
                    } else {
                        unpaidRewards.put(id, { reward with sentAt = null; lastError = "Not on the ledger: " # input.note });
                    };
                };
            };
        };
        return #Ok({ auth = "You resolved " # Nat.toText(input.ids.size()) # " unpaid rewards" });
    };

    // Records every reward of a challenge before the first one is sent. Returns what to send: these, then earlier unpaid ones.
    private func recordRewardsForChallenge(challengeWinnerDeclaration : Types.ChallengeWinnerDeclaration) : [Nat] {
        let earlierRewards : [Nat] = getRewardsToRetry();
        let newRewards = Buffer.Buffer<Nat>(0);
        func record(participantEntry : Types.ChallengeParticipantEntry) {
            if (participantEntry.reward.amount > 0) {
                newRewards.add(recordReward(challengeWinnerDeclaration.challengeId, participantEntry));
            };
        };
        record(challengeWinnerDeclaration.winner);
        record(challengeWinnerDeclaration.secondPlace);
        record(challengeWinnerDeclaration.thirdPlace);
        List.iterate(challengeWinnerDeclaration.participants, record);
        return Array.append<Nat>(Buffer.toArray(newRewards), earlierRewards);
    };

    // Helper function to finalize an open challenge (close, declare winner, distribute reward)
    private func finalizeOpenChallenge(challengeId : Text) : async Bool {
        // Close the challenge
        switch (closeChallenge(challengeId)) {
            case (false) {
                return false;
            };
            case (true) {
                // Rank scored responses and declare winner
                let rankResult : ?Types.ChallengeWinnerDeclaration = rankScoredResponsesForChallenge(challengeId);
                switch (rankResult) {
                    case (null) {
                        return false;
                    };
                    case (?challengeWinnerDeclaration) {
                        D.print("GameState: finalizeOpenChallenge - ranked and declared winner: " # debug_show(challengeWinnerDeclaration));
                        // Distribute reward to winners and participants
                        try {
                            ignore await* startRewards(recordRewardsForChallenge(challengeWinnerDeclaration));
                        } catch (e) {
                            D.print("GameState: finalizeOpenChallenge - " # Error.message(e));
                        };
                        ignore increaseTotalProtocolCyclesBurnt(CYCLES_BURNT_WINNER_DECLARATION);
                        if (List.size<Types.Challenge>(archivedChallenges) >= THRESHOLD_ARCHIVE_CLOSED_CHALLENGES / 10) {
                            // If the archived challenges storage is getting too big, migrate them to another canister and remove related data
                            ignore migrateArchivedChallenges();
                        };
                        return true;
                    };
                };
            };
        };
    };

    // Function for Judge canister to add a new scored response
    public shared (msg) func addScoredResponse(scoredResponseInput : Types.ScoredResponseInput) : async Types.ScoredResponseResult {
        D.print("GameState: addScoredResponse - entered");
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        // Only official Judge canisters may call this
        switch (getJudgeCanister(Principal.toText(msg.caller))) {
            case (null) { 
                D.print("GameState: addScoredResponse - 01");
                return #Err(#Unauthorized); 
                };
            case (?_judgeEntry) {
                // Sanity checks on scored response
                if (scoredResponseInput.judgedBy != msg.caller) {
                    D.print("GameState: addScoredResponse - 02");
                    return #Err(#Unauthorized);
                };
                // Verify that challenge is open
                if (not verifyChallenge(#Open, scoredResponseInput.challengeId)) {
                    D.print("GameState: addScoredResponse - 03");
                    return #Err(#InvalidId);
                };

                // Change submissionStatus of the submission in submissionsStorage to #Judged
                let submissionId : Text = scoredResponseInput.submissionId;
                let submission : Types.ChallengeResponseSubmission = {
                    challengeTopic : Text = scoredResponseInput.challengeTopic;
                    challengeTopicId : Text = scoredResponseInput.challengeTopicId;
                    challengeTopicCreationTimestamp : Nat64 = scoredResponseInput.challengeTopicCreationTimestamp;
                    challengeTopicStatus : Types.ChallengeTopicStatus = scoredResponseInput.challengeTopicStatus;
                    cyclesGenerateChallengeGsChctrl : Nat = scoredResponseInput.cyclesGenerateChallengeGsChctrl;
                    cyclesGenerateChallengeChctrlChllm : Nat = scoredResponseInput.cyclesGenerateChallengeChctrlChllm;
                    challengeQuestion : Text = scoredResponseInput.challengeQuestion;
                    challengeQuestionSeed : Nat32 = scoredResponseInput.challengeQuestionSeed;
                    mainerPromptId : Text = scoredResponseInput.mainerPromptId;
                    mainerMaxContinueLoopCount : Nat = scoredResponseInput.mainerMaxContinueLoopCount;
                    mainerNumTokens : Nat64 = scoredResponseInput.mainerNumTokens;
                    mainerTemp : Float = scoredResponseInput.mainerTemp;
                    judgePromptId : Text = scoredResponseInput.judgePromptId;
                    challengeId : Text = scoredResponseInput.challengeId;
                    challengeCreationTimestamp : Nat64 = scoredResponseInput.challengeCreationTimestamp;
                    challengeCreatedBy : Types.CanisterAddress = scoredResponseInput.challengeCreatedBy;
                    challengeStatus : Types.ChallengeStatus = scoredResponseInput.challengeStatus;
                    challengeClosedTimestamp : ?Nat64 = scoredResponseInput.challengeClosedTimestamp;
                    cyclesSubmitResponse : Nat = scoredResponseInput.cyclesSubmitResponse;
                    protocolOperationFeesCut : Nat = scoredResponseInput.protocolOperationFeesCut;
                    cyclesGenerateResponseSactrlSsctrl : Nat = scoredResponseInput.cyclesGenerateResponseSactrlSsctrl;
                    cyclesGenerateResponseSsctrlGs : Nat = scoredResponseInput.cyclesGenerateResponseSsctrlGs;
                    cyclesGenerateResponseSsctrlSsllm : Nat = scoredResponseInput.cyclesGenerateResponseSsctrlSsllm;
                    cyclesGenerateResponseOwnctrlGs : Nat = scoredResponseInput.cyclesGenerateResponseOwnctrlGs;
                    cyclesGenerateResponseOwnctrlOwnllmLOW : Nat = scoredResponseInput.cyclesGenerateResponseOwnctrlOwnllmLOW;
                    cyclesGenerateResponseOwnctrlOwnllmMEDIUM : Nat = scoredResponseInput.cyclesGenerateResponseOwnctrlOwnllmMEDIUM;
                    cyclesGenerateResponseOwnctrlOwnllmHIGH : Nat = scoredResponseInput.cyclesGenerateResponseOwnctrlOwnllmHIGH;
                    challengeQueuedId : Text = scoredResponseInput.challengeQueuedId;
                    challengeQueuedBy : Principal = scoredResponseInput.challengeQueuedBy;
                    challengeQueuedTo : Principal = scoredResponseInput.challengeQueuedTo;
                    challengeQueuedTimestamp : Nat64 = scoredResponseInput.challengeQueuedTimestamp;
                    challengeAnswer : Text = scoredResponseInput.challengeAnswer;
                    challengeAnswerSeed : Nat32 = scoredResponseInput.challengeAnswerSeed;
                    submittedBy : Principal = scoredResponseInput.submittedBy;
                    submissionId : Text = scoredResponseInput.submissionId;
                    submittedTimestamp : Nat64 = scoredResponseInput.submittedTimestamp;
                    submissionStatus: Types.ChallengeResponseSubmissionStatus = #Judged;
                    cyclesGenerateScoreGsJuctrl : Nat = scoredResponseInput.cyclesGenerateScoreGsJuctrl;
                    cyclesGenerateScoreJuctrlJullm : Nat = scoredResponseInput.cyclesGenerateScoreJuctrlJullm;
                };
                D.print("GameState: addScoredResponse - calling putSubmission (change submissionStatus to #Judged)");
                D.print("GameState: addScoredResponse - submission = " # debug_show(submission));
                if (putSubmission(submissionId, submission) == false) {
                    D.print("GameState: addScoredResponse - 04");
                    return #Err(#Other("An error updating the submission occurred"));
                };
                
                // Store scored response for challenge in scoredResponsesPerChallenge
                let scoredResponseEntry : Types.ScoredResponse = {
                    challengeTopic : Text = scoredResponseInput.challengeTopic;
                    challengeTopicId : Text = scoredResponseInput.challengeTopicId;
                    challengeTopicCreationTimestamp : Nat64 = scoredResponseInput.challengeTopicCreationTimestamp;
                    challengeTopicStatus : Types.ChallengeTopicStatus = scoredResponseInput.challengeTopicStatus;
                    cyclesGenerateChallengeGsChctrl : Nat = scoredResponseInput.cyclesGenerateChallengeGsChctrl;
                    cyclesGenerateChallengeChctrlChllm : Nat = scoredResponseInput.cyclesGenerateChallengeChctrlChllm;
                    challengeQuestion : Text = scoredResponseInput.challengeQuestion;
                    challengeQuestionSeed : Nat32 = scoredResponseInput.challengeQuestionSeed;
                    mainerPromptId : Text = scoredResponseInput.mainerPromptId;
                    mainerMaxContinueLoopCount : Nat = scoredResponseInput.mainerMaxContinueLoopCount;
                    mainerNumTokens : Nat64 = scoredResponseInput.mainerNumTokens;
                    mainerTemp : Float = scoredResponseInput.mainerTemp;
                    judgePromptId : Text = scoredResponseInput.judgePromptId;
                    challengeId : Text = scoredResponseInput.challengeId;
                    challengeCreationTimestamp : Nat64 = scoredResponseInput.challengeCreationTimestamp;
                    challengeCreatedBy : Types.CanisterAddress = scoredResponseInput.challengeCreatedBy;
                    challengeStatus : Types.ChallengeStatus = scoredResponseInput.challengeStatus;
                    challengeClosedTimestamp : ?Nat64 = scoredResponseInput.challengeClosedTimestamp;
                    cyclesSubmitResponse : Nat = scoredResponseInput.cyclesSubmitResponse;
                    protocolOperationFeesCut : Nat = scoredResponseInput.protocolOperationFeesCut;
                    cyclesGenerateResponseSactrlSsctrl : Nat = scoredResponseInput.cyclesGenerateResponseSactrlSsctrl;
                    cyclesGenerateResponseSsctrlGs : Nat = scoredResponseInput.cyclesGenerateResponseSsctrlGs;
                    cyclesGenerateResponseSsctrlSsllm : Nat = scoredResponseInput.cyclesGenerateResponseSsctrlSsllm;
                    cyclesGenerateResponseOwnctrlGs : Nat = scoredResponseInput.cyclesGenerateResponseOwnctrlGs;
                    cyclesGenerateResponseOwnctrlOwnllmLOW : Nat = scoredResponseInput.cyclesGenerateResponseOwnctrlOwnllmLOW;
                    cyclesGenerateResponseOwnctrlOwnllmMEDIUM : Nat = scoredResponseInput.cyclesGenerateResponseOwnctrlOwnllmMEDIUM;
                    cyclesGenerateResponseOwnctrlOwnllmHIGH : Nat = scoredResponseInput.cyclesGenerateResponseOwnctrlOwnllmHIGH;
                    challengeQueuedId : Text = scoredResponseInput.challengeQueuedId;
                    challengeQueuedBy : Principal = scoredResponseInput.challengeQueuedBy;
                    challengeQueuedTo : Principal = scoredResponseInput.challengeQueuedTo;
                    challengeQueuedTimestamp : Nat64 = scoredResponseInput.challengeQueuedTimestamp;
                    challengeAnswer : Text = scoredResponseInput.challengeAnswer;
                    challengeAnswerSeed : Nat32 = scoredResponseInput.challengeAnswerSeed;
                    submittedBy : Principal = scoredResponseInput.submittedBy;
                    submissionId : Text = scoredResponseInput.submissionId;
                    submittedTimestamp : Nat64 = scoredResponseInput.submittedTimestamp;
                    submissionStatus: Types.ChallengeResponseSubmissionStatus = #Judged;
                    cyclesGenerateScoreGsJuctrl : Nat = scoredResponseInput.cyclesGenerateScoreGsJuctrl;
                    cyclesGenerateScoreJuctrlJullm : Nat = scoredResponseInput.cyclesGenerateScoreJuctrlJullm;
                    judgedBy: Principal = scoredResponseInput.judgedBy;
                    score: Nat = scoredResponseInput.score;
                    scoreSeed: Nat32 = scoredResponseInput.scoreSeed;
                    judgedTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
                };
                D.print("GameState: addScoredResponse - All Good - calling putScoredResponseForChallenge");
                D.print("GameState: addScoredResponse - scoredResponseEntry = " # debug_show(scoredResponseEntry));
                ignore increaseTotalProtocolCyclesBurnt(CYCLES_BURNT_JUDGE_SCORING);
                let numberOfScoredResponsesForChallenge : Nat = putScoredResponseForChallenge(scoredResponseEntry);
                D.print("GameState: addScoredResponse - numberOfScoredResponsesForChallenge = " # debug_show(numberOfScoredResponsesForChallenge));
                D.print("GameState: addScoredResponse - THRESHOLD_SCORED_RESPONSES_PER_CHALLENGE = " # debug_show(THRESHOLD_SCORED_RESPONSES_PER_CHALLENGE));

                // Determine if ranking of scored responses can be triggered
                if (numberOfScoredResponsesForChallenge >= THRESHOLD_SCORED_RESPONSES_PER_CHALLENGE) {
                    // Design: we should close the challenge for handing out to mAIners, but we need to:
                    //       (-) accept mAIner submissions that have already received this challenge
                    //       (-) score those submissions
                    //       FOR NOW - JUST CLOSE IT AND RANK IT...
                    // Close challenge
                    D.print("GameState: addScoredResponse - reached threshold & closing the challenge: " # debug_show(scoredResponseInput.challengeQuestion));
                    switch (await finalizeOpenChallenge(scoredResponseInput.challengeId)) {
                        case (false) {};
                        case (true) {
                            // continue
                        };
                    };
                };

                // Return
                let result : Types.ScoredResponseReturn = {
                    success : Bool = true;
                };
                return #Ok(result);                                     
            };
        };
    };

    // Function to get info on the latest challenge winners
    public query (msg) func getRecentChallengeWinners() : async Types.ChallengeWinnersResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(getWinnersForRecentChallenges());
    };

    // Function to get recent protocol activity
    public query func getRecentProtocolActivity() : async Types.ProtocolActivityResult {
        let winnersForRecentChallenges : [Types.ChallengeWinnerDeclaration] = getWinnersForRecentChallenges();
        let openChallenges : [Types.Challenge] = getOpenChallenges();
        let result : Types.ProtocolActivityRecord = {
            winners = winnersForRecentChallenges;
            challenges = openChallenges;
        };
        return #Ok(result);
    };

    // Function for user to get the score of a submission by one of their mAIners
    public query (msg) func getScoreForSubmission(submissionInput : Types.SubmissionRetrievalInput) : async Types.ScoredResponseRetrievalResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };

        let result : ?Types.ScoredResponse = getScoredResponse(submissionInput.challengeId, submissionInput.submissionId);
        switch (result) {
            case (null) {
                return #Err(#InvalidId);
            };
            case (?scoredResponse) {
                // Only owner of mAIner is allowed to retrieve this
                switch (getUserMainerAgents(msg.caller)) {
                    case (null) {
                        return #Err(#Unauthorized);
                    };
                    case (?userMainerEntries) {
                        let submittedBy : Text = Principal.toText(scoredResponse.submittedBy);
                        switch (List.find<Types.OfficialMainerAgentCanister>(userMainerEntries, func(mainerEntry: Types.OfficialMainerAgentCanister) : Bool { mainerEntry.address == submittedBy } )) {
                            case (null) {
                                return #Err(#Unauthorized);
                            };
                            case (?userMainerEntry) {
                                return #Ok(scoredResponse);
                            };
                        };
                    };
                };
            };
        };
    };

    public query func getProtocolTotalCyclesBurnt() : async Types.CyclesBurntResult {
        return #Ok(TOTAL_PROTOCOL_CYCLES_BURNT);
    };

    public shared query (msg) func getOfficialCanistersAdmin() : async [Types.OfficialProtocolCanister] {
        if (not Principal.isController(msg.caller)) {
            return [];
        };
        var officialCanisters : List.List<Types.OfficialProtocolCanister> = List.nil<Types.OfficialProtocolCanister>();
        for (canisterEntry in mainerCreatorCanistersStorage.vals()) {
            officialCanisters := List.push<Types.OfficialProtocolCanister>(canisterEntry, officialCanisters);    
        };
        for (canisterEntry in judgeCanistersStorage.vals()) {
            officialCanisters := List.push<Types.OfficialProtocolCanister>(canisterEntry, officialCanisters);    
        };
        for (canisterEntry in challengerCanistersStorage.vals()) {
            officialCanisters := List.push<Types.OfficialProtocolCanister>(canisterEntry, officialCanisters);    
        };
        for (canisterEntry in sharedServiceCanistersStorage.vals()) {
            officialCanisters := List.push<Types.OfficialProtocolCanister>(canisterEntry, officialCanisters);    
        };
        return List.toArray(officialCanisters);        
    };

// ============================================================================
    // NFT COMPATIBILITY FUNCTIONS (ICRC-7 and ICRC-37)
    // See NFT.mo for additional NFT functions not actively used by marketplace
    // ============================================================================
    
    // --- Static metadata functions (delegated to NFT module) ---
    public query func icrc7_symbol() : async Text {
        return NFT.symbol();
    };

    public query func icrc7_name() : async Text {
        return NFT.name();
    };

    public query func icrc7_description() : async ?Text {
        return NFT.description();
    };

    public query func icrc7_logo() : async ?Text {
        return NFT.logo();
    };

    public query func icrc7_collection_metadata() : async [(Text, ICRC7.Value)] {
        return NFT.collectionMetadata();
    };

    public query func icrc10_supported_standards() : async ICRC7.SupportedStandards {
        return NFT.supportedStandards();
    };

    // --- Marketplace-essential ICRC-7 functions ---
    
    public query func icrc7_total_supply() : async Nat {
        return marketplaceListedMainerAgentsStorage.size();
    };

    public query func icrc7_token_metadata(token_ids: [Nat]) : async [?[(Text, ICRC7.Value)]]{
        // Retrieve all mAIner marketplace listings
        let listings : [Types.MainerMarketplaceListing] = getAllMarketplaceListedMainers();
        // Convert each listing NFT metadata (array which contains the (Text, Value) pairs)
        let out : [?[(Text, ICRC7.Value)]] = Array.map<Types.MainerMarketplaceListing, ?[(Text, ICRC7.Value)]>(
            listings,
            func (l : Types.MainerMarketplaceListing) : ?[(Text, ICRC7.Value)] {
                let meta : [(Text, ICRC7.Value)] = [
                    ("address",         #Text(l.address)),
                    ("mainerType",      #Text(debug_show(l.mainerType))),
                    ("listedTimestamp", #Nat(Nat64.toNat(l.listedTimestamp))),
                    ("listedBy",        #Text(Principal.toText(l.listedBy))),
                    ("priceE8S",        #Nat(l.priceE8S)),
                ];
                ?meta
            }
        );

        return out;
    };

    // --- NFT functions moved to NFT.mo (kept here for interface compatibility, may be removed later) ---
    
    public query func icrc7_supply_cap() : async ?Nat {
        let currentNumberOfMainers = getNumberMainerAgents(#ShareAgent);
        return ?currentNumberOfMainers;
    };

    public query (msg) func icrc7_balance_of(accounts: [TokenLedger.Account]) : async [Nat] {
        // Only allows 1 account and retrieves info for it
        if (Principal.isAnonymous(msg.caller)) {
            return [0];
        };
        if (accounts.size() != 1) {
            return [0];
        };
        switch (getMarketplaceListedMainersForUser(accounts[0].owner)) {
            case (null) { return [0]; };
            case (?userCanistersList) {
                let numberOfListings : Nat = List.size<Types.MainerMarketplaceListing>(userCanistersList);
                return [numberOfListings];
            };
        };
    };

    public query func icrc7_tokens(prev: ?Nat, take: ?Nat) : async [Nat] {
        let total = marketplaceListedMainerAgentsStorage.size();
        return NFT.generateTokenIds(total);
    };

    public shared(msg) func icrc37_approve_tokens(args: [ICRC37.Service.ApproveTokenArg]) : async [?ICRC37.Service.ApproveTokenResult] {
        /* type Account = record { owner : principal; subaccount : opt Subaccount };

        type ApprovalInfo = record {
            spender : Account;             // Game State (no Subaccount) but doesn't need to be checked
            from_subaccount : opt blob;    // null
            expires_at : opt nat64; // null
            memo : opt blob; // mAIner address
            created_at_time : nat64; // doesn't matter, canister will create a timestamp
        };

        type ApproveTokenArg = record {
            token_id : nat; // price (for listing)
            approval_info : ApprovalInfo;
        }; */
        /* type ApproveTokenResult = variant {
            Ok : nat; // Transaction index for successful approval
            Err : ApproveTokenError;
        };

        type ApproveTokenError = variant {
            InvalidSpender;
            Unauthorized;
            NonExistingTokenId;
            TooOld;
            CreatedInFuture : record { ledger_time: nat64 };
            GenericError : record { error_code : nat; message : text };
            GenericBatchError : record { error_code : nat; message : text };
        }; */
        // mAIner Owner lists one of their mAIners (this call only works for one mAIner, thus first entry in array args)
        if (Principal.isAnonymous(msg.caller)) {
            return [?#Err(#Unauthorized)];
        };
        if (not MARKETPLACE_OPEN) {
            return [?#Err(#GenericError({ error_code = 3; message = MARKETPLACE_CLOSED_MESSAGE }))];
        };
        if (args.size() != 1) {
            return [?#Err(#Unauthorized)];
        };
        let approveTokenArg : ICRC37.Service.ApproveTokenArg = args[0];
        D.print("GameState: icrc37_approve_tokens - approveTokenArg: "# debug_show(approveTokenArg));
        if (approveTokenArg.token_id < 1000000) {
            // Price has to be at least 0.01 ICP
            D.print("GameState: icrc37_approve_tokens - specified price to small: "# debug_show(approveTokenArg.token_id));
            return [?#Err(#Unauthorized)];
        };
        // Get mAIner address from memo
        switch (approveTokenArg.approval_info.memo) {
            case (null) {
                // No mAIner canister specified
                D.print("GameState: icrc37_approve_tokens - no mAIner canister specified (as memo): "# debug_show(approveTokenArg.approval_info.memo));
                return [?#Err(#Unauthorized)];
            };
            case (?approvalMemo) {
                let text = Text.decodeUtf8(approvalMemo);
                switch (text) {
                    case (null) {
                        // No mAIner canister specified
                        D.print("GameState: icrc37_approve_tokens - no mAIner canister received from decoded memo: "# debug_show(approvalMemo));
                        return [?#Err(#Unauthorized)];
                    };
                    case (?mainerAddress) {
                        D.print("GameState: icrc37_approve_tokens - specified mainerAddress (in memo): "# debug_show(mainerAddress));
                        // Confirm caller owns mAIner
                        switch (getUserMainerAgents(msg.caller)) {
                            case (null) {
                                D.print("GameState: icrc37_approve_tokens - caller does not own any mAIners: "# debug_show(msg.caller));
                                return [?#Err(#Unauthorized)];
                            };
                            case (?userMainerEntries) {
                                switch (List.find<Types.OfficialMainerAgentCanister>(userMainerEntries, func(mainerEntry: Types.OfficialMainerAgentCanister) : Bool { mainerEntry.address == mainerAddress } )) {
                                    case (null) {
                                        D.print("GameState: icrc37_approve_tokens - caller does not own the mAIner: "# debug_show(msg.caller));
                                        return [?#Err(#NonExistingTokenId)];
                                    };
                                    case (?userMainerEntry) {
                                        D.print("GameState: icrc37_approve_tokens - specified mAIner exists: "# debug_show(userMainerEntry));
                                        // Sanity checks on userMainerEntry (i.e. address provided is correct and matches entry info)
                                        switch (userMainerEntry.canisterType) {
                                            case (#MainerAgent(mainerAgentCanisterType)) {
                                                // Check that mAIner is not reserved currently
                                                if (isMarketplacePurchaseRunning(mainerAddress)) {
                                                    return [?#Err(#GenericError({ error_code = 4; message = PURCHASE_RUNNING_MESSAGE }))];
                                                };
                                                switch (getMarketplaceReservedMainer(mainerAddress)) {
                                                    case (?canisterEntry) { return [?#Err(#Unauthorized)]; }; // The mAIner is currently reserved and thus in the process of being bought
                                                    case (null) {
                                                        // Add mAIner to listings
                                                        let entry : Types.MainerMarketplaceListing = {
                                                            address : Types.CanisterAddress = userMainerEntry.address;
                                                            mainerType: Types.MainerAgentCanisterType = mainerAgentCanisterType;
                                                            listedTimestamp : Nat64 = Nat64.fromNat(Int.abs(Time.now()));
                                                            listedBy : Principal = msg.caller;
                                                            priceE8S : Nat = approveTokenArg.token_id;
                                                            reservedBy : ?Principal = null;
                                                        };
                                                        let result = putMarketplaceListedMainer(entry);
                                                        D.print("GameState: icrc37_approve_tokens - added mAIner to listings: "# debug_show(entry));
                                                        return [?#Ok(getNextMainerMarketplaceTransactionId())];                                                
                                                    };
                                                };
                                            };
                                            case (_) { return [?#Err(#Unauthorized)]; }
                                        };
                                    };
                                };
                            };
                        };                        
                    }; 
                };
            }; 
        };
    };

    public shared(msg) func icrc37_revoke_token_approvals<system>(args: [ICRC37.Service.RevokeTokenApprovalArg]) : async [?ICRC37.Service.RevokeTokenApprovalResult] {
        /* type RevokeTokenApprovalArg = record {
            spender : opt Account;      // null revokes matching approvals for all spenders
            from_subaccount : opt blob; // null refers to the default subaccount
            token_id : nat;
            memo : opt blob; // only field that matters: use for mAIner's id (canister address)
            created_at_time : opt nat64;
        };

        type RevokeTokenApprovalResponse = variant {
            Ok : nat; // Transaction index for successful approval revocation
            Err : RevokeTokenApprovalError;
        };

        type RevokeTokenApprovalError = variant {
            ApprovalDoesNotExist;
            Unauthorized;
            NonExistingTokenId;
            TooOld;
            CreatedInFuture : record { ledger_time: nat64 };
            GenericError : record { error_code : nat; message : text };
            GenericBatchError : record { error_code : nat; message : text };
        }; */
        if (Principal.isAnonymous(msg.caller)) {
            return [?#Err(#Unauthorized)];
        };
        if (args.size() != 1) {
            return [?#Err(#Unauthorized)];
        };
        let revokeTokenArg : ICRC37.Service.RevokeTokenApprovalArg = args[0];
        D.print("GameState: icrc37_revoke_token_approvals - revokeTokenArg: "# debug_show(revokeTokenArg));
        // Get mAIner address from memo
        switch (revokeTokenArg.memo) {
            case (null) {
                // No mAIner canister specified
                D.print("GameState: icrc37_revoke_token_approvals - No mAIner canister specified by caller: "# debug_show(msg.caller));
                return [?#Err(#Unauthorized)];
            };
            case (?revokeMemo) {
                let text = Text.decodeUtf8(revokeMemo);
                switch (text) {
                    case (null) {
                        // No mAIner canister specified
                        D.print("GameState: icrc37_revoke_token_approvals - No mAIner canister specified by caller: "# debug_show(msg.caller));
                        return [?#Err(#Unauthorized)];
                    };
                    case (?mainerAddress) {
                        // Confirm caller owns mAIner
                        switch (getUserMainerAgents(msg.caller)) {
                            case (null) {
                                D.print("GameState: icrc37_revoke_token_approvals - caller doesn't own any mAIner: "# debug_show(msg.caller));
                                return [?#Err(#Unauthorized)];
                            };
                            case (?userMainerEntries) {
                                switch (List.find<Types.OfficialMainerAgentCanister>(userMainerEntries, func(mainerEntry: Types.OfficialMainerAgentCanister) : Bool { mainerEntry.address == mainerAddress } )) {
                                    case (null) {
                                        D.print("GameState: icrc37_revoke_token_approvals - caller doesn't own mAIner: "# debug_show(msg.caller));
                                        return [?#Err(#Unauthorized)];
                                    };
                                    case (?userMainerEntry) {
                                        D.print("GameState: icrc37_revoke_token_approvals - mAIner exists: "# debug_show(userMainerEntry));
                                        switch (userMainerEntry.canisterType) {
                                            case (#MainerAgent(mainerAgentCanisterType)) {
                                                // Check that mAIner is listed currently
                                                switch (getMarketplaceListedMainer(mainerAddress)) {
                                                    case (null) { return [?#Err(#Unauthorized)]; };
                                                    case (?canisterEntry) {
                                                        // Remove mAIner from listings
                                                        switch (removeMarketplaceListedMainer(mainerAddress)) {
                                                            case (false) { return [?#Err(#Unauthorized)]; };
                                                            case (true) {
                                                                D.print("GameState: icrc37_revoke_token_approvals - removed mAIner from listings: "# debug_show(canisterEntry));
                                                                return [?#Ok(getNextMainerMarketplaceTransactionId())];                                                
                                                            };
                                                        };                                                
                                                    };
                                                };
                                            };
                                            case (_) { return [?#Err(#Unauthorized)]; }
                                        };
                                    };
                                };
                            };
                        };                        
                    }; 
                };
            }; 
        };
    };

    // Record mAIner transfer failures an admin must check on
    var marketplaceMainerTransferFailuresStorageStable : [(Nat, Types.MainerTransferFailure)] = [];
    transient var marketplaceMainerTransferFailuresStorage : HashMap.HashMap<Nat, Types.MainerTransferFailure> = HashMap.HashMap(0, Nat.equal, Hash.hash); 

    var resolvedMarketplaceMainerTransferFailures : List.List<Types.MainerTransferFailure> = List.nil<Types.MainerTransferFailure>();

    private func putMainerTransferFailure(entry : Types.MainerTransferFailure) : Types.MainerTransferFailure {
        marketplaceMainerTransferFailuresStorage.put(entry.transactionId, entry);
        return entry;
    };

    private func getAllMainerTransferFailures() : [Types.MainerTransferFailure] {
        return Iter.toArray(marketplaceMainerTransferFailuresStorage.vals());
    };

    private func resolveMainerTransferFailure(resolveInput : Types.ResolveMainerTransferFailureInput) : Bool {
        switch (marketplaceMainerTransferFailuresStorage.get(resolveInput.transactionId)) {
            case (null) { return false; };
            case (?failureEntry) {
                let resolvedEntry : Types.MainerTransferFailure = {
                    transactionId : Nat = failureEntry.transactionId;
                    seller : Principal = failureEntry.seller;
                    buyer : Principal = failureEntry.buyer;
                    mainerListing : Types.MainerMarketplaceListing = failureEntry.mainerListing;
                    failureTimestamp : Nat64 = failureEntry.failureTimestamp;
                    failureReason : Text = failureEntry.failureReason;
                    resolvedTimestamp : ?Nat64 = ?Nat64.fromNat(Int.abs(Time.now()));
                    resolvedBy : ?Principal = ?resolveInput.resolvedBy;
                    resolvedNote : ?Text = ?resolveInput.resolvedNote;
                };
                resolvedMarketplaceMainerTransferFailures := List.push<Types.MainerTransferFailure>(resolvedEntry, resolvedMarketplaceMainerTransferFailures);

                let removeResult = marketplaceMainerTransferFailuresStorage.remove(resolveInput.transactionId);
                return true;
            };
        };
    };

    public query (msg) func getMainerTransferFailuresAdmin() : async Types.MainerTransferFailuresResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        return #Ok(getAllMainerTransferFailures());
    };

    public query (msg) func resolveMainerTransferFailureAdmin(resolveInput : Types.ResolveMainerTransferFailureInput) : async Bool {
        if (Principal.isAnonymous(msg.caller)) {
            return false;
        };
        if (not Principal.isController(msg.caller)) {
            return false;
        };
        let resolveInputWithCaller : Types.ResolveMainerTransferFailureInput = {
            transactionId : Nat = resolveInput.transactionId;
            resolvedBy : Principal = msg.caller;
            resolvedNote : Text = resolveInput.resolvedNote;
        };
        return resolveMainerTransferFailure(resolveInputWithCaller);
    };

    // resolveMainerTransferFailureAdmin is a query, so it stores nothing. This one does. Closing sends nothing.
    public shared (msg) func closeMainerTransferFailureAdmin(input : Types.CloseMainerTransferFailureInput) : async Types.AuthRecordResult {
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not resolveMainerTransferFailure({ transactionId = input.transactionId; resolvedBy = msg.caller; resolvedNote = input.note })) {
            return #Err(#InvalidId);
        };
        return #Ok({ auth = "You closed mAIner transfer failure " # Nat.toText(input.transactionId) });
    };

    public query (msg) func getResolvedMainerTransferFailuresAdmin() : async Types.MainerTransferFailuresResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        return #Ok(List.toArray<Types.MainerTransferFailure>(resolvedMarketplaceMainerTransferFailures));
    };

    public shared(msg) func icrc37_transfer_from<system>(args: [ICRC37.Service.TransferFromArg]) : async [?ICRC37.Service.TransferFromResult] {
        /* type TransferFromArg = record {
            spender_subaccount: opt blob; // The subaccount of the caller (used to identify the spender)
            from : Account;
            to : Account;
            token_id : nat;
            memo : opt blob; // Used as mAIner's address
            created_at_time : opt nat64;
        };

        type TransferFromResult = variant {
            Ok : nat; // Transaction index for successful transfer
            Err : TransferFromError;
        };

        type TransferFromError = variant {
            InvalidRecipient;
            Unauthorized;
            NonExistingTokenId;
            TooOld;
            CreatedInFuture : record { ledger_time: nat64 };
            Duplicate : record { duplicate_of : nat };
            GenericError : record { error_code : nat; message : text };
            GenericBatchError : record { error_code : nat; message : text };
        }; */
        if (Principal.isAnonymous(msg.caller)) {
            return [?#Err(#Unauthorized)];
        };
        if (not MARKETPLACE_OPEN) {
            return [?#Err(#GenericError({ error_code = 3; message = MARKETPLACE_CLOSED_MESSAGE }))];
        };
        if (args.size() != 1) {
            return [?#Err(#Unauthorized)];
        };
        let transferTokenArg : ICRC37.Service.TransferFromArg = args[0];
        D.print("GameState: icrc37_transfer_from - transferTokenArg: "# debug_show(transferTokenArg));
        // The memo is the address of the mAIner
        let mainerAddress : Text = switch (transferTokenArg.memo) {
            case (null) { return [?#Err(#Unauthorized)]; };
            case (?transferMemo) {
                switch (Text.decodeUtf8(transferMemo)) {
                    case (null) { return [?#Err(#Unauthorized)]; };
                    case (?address) { address };
                };
            };
        };
        if (isMarketplacePurchaseRunning(mainerAddress)) {
            return [?#Err(#GenericError({ error_code = 4; message = PURCHASE_RUNNING_MESSAGE }))];
        };
        let reservation : Types.MainerMarketplaceListing = switch (getMarketplaceReservedMainer(mainerAddress)) {
            case (null) { return [?#Err(#Unauthorized)]; };
            case (?entry) { entry };
        };
        if (reservation.reservedBy != ?msg.caller) {
            D.print("GameState: icrc37_transfer_from - mAIner isn't reserved by the caller: "# debug_show(msg.caller) # debug_show(reservation));
            return [?#Err(#Unauthorized)];
        };
        switch (getMainerAgentCanister(mainerAddress)) {
            case (null) { return [?#Err(#InvalidRecipient)]; };
            case (?mainerEntry) {
                if (mainerEntry.ownedBy != reservation.listedBy) {
                    D.print("GameState: icrc37_transfer_from - seller doesn't own the mAIner: "# debug_show(mainerEntry) # debug_show(reservation));
                    return [?#Err(#Unauthorized)];
                };
            };
        };
        let mainerCreatorAddress : Text = switch (getNextMainerCreatorCanisterEntry()) {
            case (null) {
                D.print("GameState: icrc37_transfer_from - no mAIner Creator canister registered");
                return [?#Err(#Unauthorized)];
            };
            case (?mainerCreatorEntry) { mainerCreatorEntry.address };
        };
        let protocolFee : Nat = (reservation.priceE8S * protocolOperationFeesCut) / 100;
        if (protocolFee + ICP_LEDGER_FEE_E8S > reservation.priceE8S) {
            return [?#Err(#GenericError({ error_code = 2; message = "Error calculating seller's amount based on price" }))];
        };
        let sellerAmountE8s : Nat = reservation.priceE8S - protocolFee - ICP_LEDGER_FEE_E8S;

        var settled : Bool = false;
        marketplacePurchasesRunning.put(mainerAddress, ());
        try {
            let result = await* purchaseReservedMainer(reservation, msg.caller, mainerCreatorAddress, sellerAmountE8s, protocolFee);
            settled := true;
            return [?result];
        } catch (e) {
            return [?#Err(#GenericError({ error_code = 2; message = "The purchase stopped halfway: " # Error.message(e) }))];
        } finally {
            // Also runs when the code after an await traps
            if (not settled) {
                recordMarketplaceFailure(reservation, msg.caller, "The purchase stopped halfway: check the ledger for the payment, a refund and the payout");
            };
            // Whatever the outcome, the reservation ends. An unsold mAIner is listed again.
            ignore removeMarketplaceReservedMainer(mainerAddress);
            marketplacePurchasesRunning.delete(mainerAddress);
        };
    };

    // mAIners that are being bought right now. Until the purchase ends, nothing else may
    // change their listing or reservation. Transient: a canister only stops for an upgrade once its calls have ended.
    transient let marketplacePurchasesRunning : HashMap.HashMap<Text, ()> = HashMap.HashMap(0, Text.equal, Text.hash);
    transient let PURCHASE_RUNNING_MESSAGE : Text = "This mAIner is being bought right now";

    private func isMarketplacePurchaseRunning(mainerAddress : Text) : Bool {
        marketplacePurchasesRunning.get(mainerAddress) != null;
    };

    private func recordMarketplaceFailure(reservation : Types.MainerMarketplaceListing, buyer : Principal, reason : Text) {
        ignore putMarketplaceFailure(reservation, buyer, reason);
    };

    private func putMarketplaceFailure(reservation : Types.MainerMarketplaceListing, buyer : Principal, reason : Text) : Types.MainerTransferFailure {
        D.print("GameState: putMarketplaceFailure - "# reason # " "# debug_show(reservation));
        putMainerTransferFailure({
            transactionId = getNextMainerMarketplaceTransactionId();
            seller = reservation.listedBy;
            buyer;
            mainerListing = reservation;
            failureTimestamp = Nat64.fromNat(Int.abs(Time.now()));
            failureReason = reason;
            resolvedTimestamp = null;
            resolvedBy = null;
            resolvedNote = null;
        });
    };

    // Sends a transfer, and sends it once more when the ledger's answer is lost. The transfer needs a created_at_time
    // and a unique memo: the ledger then refuses the second one as a duplicate if the first one went through.
    // #Unknown: the ICP may have moved, so it must not be sent again without a look at the ledger.
    private func transferOnce(send : () -> async* TokenLedger.Result_3) : async* { #Done : Nat; #Refused : Text; #Unknown : Text } {
        var lost : Text = "";
        for (_ in Iter.range(1, 2)) {
            try {
                switch (await* send()) {
                    case (#Ok(blockIndex)) { return #Done(blockIndex); };
                    case (#Err(#Duplicate({ duplicate_of }))) { return #Done(duplicate_of); };
                    case (#Err(error)) {
                        if (lost == "") { return #Refused(debug_show(error)); };
                        return #Unknown(lost # debug_show(error));
                    };
                };
            } catch (e) {
                lost := lost # "no answer: " # Error.message(e) # "; ";
            };
        };
        return #Unknown(lost);
    };

    // Pays ICP of a purchase out of the default account. Returns the block, or what an admin must know when that failed.
    private func payFromMarketplace(to : Principal, amountE8s : Nat, purpose : Text, paymentBlock : Nat) : async* Types.Result<Nat, Text> {
        let memo : Text = purpose # " " # Nat.toText(paymentBlock);
        let transferArg : TokenLedger.TransferArg = {
            to = { owner = to; subaccount = null };
            fee = ?ICP_LEDGER_FEE_E8S;
            memo = ?Text.encodeUtf8(memo);
            from_subaccount = null;
            created_at_time = ?Nat64.fromNat(Int.abs(Time.now()));
            amount = amountE8s;
        };
        let details : Text = Nat.toText(amountE8s) # " e8s to " # Principal.toText(to) # ", memo '" # memo # "': ";
        try {
            switch (await* transferOnce(func() : async* TokenLedger.Result_3 { await ICP_LEDGER_ACTOR.icrc1_transfer(transferArg) })) {
                case (#Done(blockIndex)) { #Ok(blockIndex) };
                case (#Refused(error)) { #Err("Not sent: " # details # error) };
                case (#Unknown(error)) { #Err(UNKNOWN_IF_SENT # details # error) };
            };
        } catch (e) {
            #Err(UNKNOWN_IF_SENT # details # Error.message(e));
        };
    };

    // The caller has checked the reservation and holds the mAIner in marketplacePurchasesRunning
    private func purchaseReservedMainer(reservation : Types.MainerMarketplaceListing, buyer : Principal, mainerCreatorAddress : Text, sellerAmountE8s : Nat, protocolFeeE8s : Nat) : async* ICRC37.Service.TransferFromResult {
        let mainerAddress : Text = reservation.address;
        let seller : Principal = reservation.listedBy;
        let priceE8s : Nat = reservation.priceE8S;

        // Take the approved ICP from the buyer
        let paymentArgs : TokenLedger.TransferFromArgs = {
            from = { owner = buyer; subaccount = null };
            to = { owner = Principal.fromActor(this); subaccount = null };
            amount = priceE8s;
            fee = ?ICP_LEDGER_FEE_E8S;
            memo = ?Text.encodeUtf8(mainerAddress);
            created_at_time = ?Nat64.fromNat(Int.abs(Time.now()));
            spender_subaccount = null;
        };
        let payment = try {
            await* transferOnce(func() : async* TokenLedger.Result_3 { await ICP_LEDGER_ACTOR.icrc2_transfer_from(paymentArgs) });
        } catch (e) {
            #Unknown(Error.message(e));
        };
        let paymentBlock : Nat = switch (payment) {
            case (#Done(blockIndex)) { blockIndex };
            case (#Refused(error)) {
                return #Err(#GenericError({ error_code = 1; message = "ICP payment transfer failed: " # error }));
            };
            case (#Unknown(error)) {
                recordMarketplaceFailure(reservation, buyer, "Unknown if the buyer paid, check the ledger: " # error);
                return #Err(#GenericError({ error_code = 5; message = "The ICP ledger did not confirm the payment. Your ICP may have been taken: check your balance before you try again. The case is recorded for the funnAI team" }));
            };
        };
        putMarketplacePaymentBlock(paymentBlock);

        // Grant the buyer #AdminQuery on the mAIner canister via mAIner Creator
        let creatorCanisterActor = actor (mainerCreatorAddress) : Types.MainerCreator_Actor;
        let grantError : ?Text = switch (getMainerAgentCanister(mainerAddress)) {
            case (null) { ?"mAIner not found" };
            case (?mainerEntry) {
                try {
                    switch (await creatorCanisterActor.assignAdminRoleOnMainerCanister({ mainerEntry; principal = Principal.toText(buyer); role = #AdminQuery; note = "mAIner owner" })) {
                        case (#Ok(_)) { null };
                        case (#Err(error)) { ?debug_show(error) };
                    };
                } catch (e) {
                    ?Error.message(e);
                };
            };
        };
        D.print("GameState: purchaseReservedMainer - grantError: "# debug_show(grantError));

        // Read the entry again: an admin method may have changed it during the calls
        let currentEntry : ?Types.OfficialMainerAgentCanister = getMainerAgentCanister(mainerAddress);
        switch (grantError, currentEntry) {
            case (null, ?mainerEntry) {
                if (mainerEntry.ownedBy == seller) {
                    return await* completeSale(reservation, mainerEntry, buyer, creatorCanisterActor, sellerAmountE8s, protocolFeeE8s, paymentBlock);
                };
            };
            case (_) {};
        };

        // The mAIner was not transferred, so refund the buyer
        let refund : Types.Result<Nat, Text> = try {
            await* payFromMarketplace(buyer, priceE8s - ICP_LEDGER_FEE_E8S, "refund", paymentBlock);
        } catch (e) {
            #Err(Error.message(e));
        };

        let refundMessage : Text = switch (refund) {
            case (#Ok(_)) { "Controller update failed, ICP refunded" };
            case (#Err(error)) {
                recordMarketplaceFailure(reservation, buyer, "Refund to the buyer failed. " # error);
                "Controller update failed, error refunding ICP";
            };
        };

        // The role can be there even when the grant reported an error, if only its answer was lost
        switch (currentEntry) {
            case (?mainerEntry) {
                if (mainerEntry.ownedBy != buyer) {
                    let revokeError : ?Text = try { await* revokeMainerRole(creatorCanisterActor, mainerEntry, buyer) } catch (e) { ?Error.message(e) };
                    switch (grantError, revokeError) {
                        case (null, ?error) { recordMarketplaceFailure(reservation, buyer, "revokeAdminRoleOnMainerCanister failed for the refunded buyer: " # error) };
                        case (_) {};
                    };
                };
            };
            case (null) {};
        };

        return #Err(#GenericError({ error_code = 2; message = refundMessage }));
    };

    private func revokeMainerRole(creatorCanisterActor : Types.MainerCreator_Actor, mainerEntry : Types.OfficialMainerAgentCanister, user : Principal) : async* ?Text {
        try {
            switch (await creatorCanisterActor.revokeAdminRoleOnMainerCanister({ mainerEntry; principal = Principal.toText(user) })) {
                case (#Ok(_)) { null };
                case (#Err(error)) { ?debug_show(error) };
            };
        } catch (e) {
            ?Error.message(e);
        };
    };

    // From here on the sale stands: a step that fails is recorded for an admin and doesn't stop the next one
    private func completeSale(reservation : Types.MainerMarketplaceListing, mainerEntry : Types.OfficialMainerAgentCanister, buyer : Principal, creatorCanisterActor : Types.MainerCreator_Actor, sellerAmountE8s : Nat, protocolFeeE8s : Nat, paymentBlock : Nat) : async* ICRC37.Service.TransferFromResult {
        let seller : Principal = mainerEntry.ownedBy;
        let newMainerEntry : Types.OfficialMainerAgentCanister = { mainerEntry with ownedBy = buyer };
        ignore putMainerAgentCanister(mainerEntry.address, newMainerEntry);
        ignore removeUserMainerAgent(mainerEntry);
        ignore putUserMainerAgent(newMainerEntry);
        marketplaceSalesHistory.add({
            mainerAddress = mainerEntry.address;
            seller;
            buyer;
            priceE8S = reservation.priceE8S;
            saleTimestamp = Nat64.fromNat(Int.abs(Time.now()));
        });
        ignore removeMarketplaceReservedMainer(mainerEntry.address);
        forgetLatestReservation(buyer);
        // Should not be needed but remove from listings just in case
        ignore removeMarketplaceListedMainer(mainerEntry.address);

        // After the grant to the buyer, so the mAIner always has an authorised reader. A role that stays
        // behind is read-only: a privacy leak to clean up, not a way to drain or seize the canister.
        let revokeError : ?Text = try { await* revokeMainerRole(creatorCanisterActor, mainerEntry, seller) } catch (e) { ?Error.message(e) };
        switch (revokeError) {
            case (null) {};
            case (?error) { recordMarketplaceFailure(reservation, buyer, "revokeAdminRoleOnMainerCanister failed for the seller: " # error) };
        };

        let payout : Types.Result<Nat, Text> = try {
            await* payFromMarketplace(seller, sellerAmountE8s, "sale", paymentBlock);
        } catch (e) {
            #Err(Error.message(e));
        };
        switch (payout) {
            case (#Ok(_)) {
                try {
                    await* startMarketplaceFeeTransfer(reservation, buyer, protocolFeeE8s, paymentBlock);
                } catch (e) {
                    D.print("GameState: completeSale - startMarketplaceFeeTransfer: " # Error.message(e));
                };
            };
            case (#Err(error)) {
                recordMarketplaceFailure(reservation, buyer, "Failed to send ICP to seller. " # error # ". The protocol fee of " # Nat.toText(protocolFeeE8s) # " e8s was not sent to the Treasury either");
            };
        };
        return #Ok(getNextMainerMarketplaceTransactionId());
    };

    // The cap of disburseIncomingFundsToTreasury is 10 ICP, which a sale above 100 ICP exceeds
    transient let MAX_MARKETPLACE_FEE_E8S : Nat = 100 * 100_000_000;
    // While its conversion is on, the Treasury swaps a notified amount to FUNNAI in one trade. So it gets no
    // notification of more than the 10 ICP that top-ups can bring: a larger fee starts no swap.
    transient let MAX_NOTIFIED_FEE_E8S : Nat = 10 * 100_000_000;
    transient let FEE_STAYED_MESSAGE : Text = "Failed to send the protocol fee to the Treasury. ";

    // The fee pays for its own transfer. The sale doesn't wait for it.
    private func startMarketplaceFeeTransfer(reservation : Types.MainerMarketplaceListing, buyer : Principal, protocolFeeE8s : Nat, paymentBlock : Nat) : async* () {
        if (protocolFeeE8s <= ICP_LEDGER_FEE_E8S) {
            return;
        };
        let details : Text = Nat.toText(protocolFeeE8s) # " e8s of the sale with payment block " # Nat.toText(paymentBlock);
        if (not DISBURSE_FUNDS_TO_TREASURY) {
            recordMarketplaceFailure(reservation, buyer, FEE_STAYED_MESSAGE # "Disbursing to the treasury is off: " # details);
            return;
        };
        if (protocolFeeE8s > MAX_MARKETPLACE_FEE_E8S) {
            recordMarketplaceFailure(reservation, buyer, FEE_STAYED_MESSAGE # "It is above the cap: " # details);
            return;
        };
        // Recorded up front and deleted on success. A stopping canister refuses its own calls,
        // so nothing else would show a fee that stayed behind when an upgrade starts right now.
        let pending = putMarketplaceFailure(reservation, buyer, "The protocol fee is on its way to the Treasury. If this entry stays, check the ledger: " # details);
        try {
            ignore sendMarketplaceFee(pending, protocolFeeE8s - ICP_LEDGER_FEE_E8S, paymentBlock);
        } catch (e) {
            ignore putMainerTransferFailure({ pending with failureReason = FEE_STAYED_MESSAGE # Error.message(e) # ": " # details });
        };
    };

    private func sendMarketplaceFee(pending : Types.MainerTransferFailure, amountE8s : Nat, paymentBlock : Nat) : async () {
        try {
            switch (await* payFromMarketplace(Principal.fromText(TREASURY_CANISTER_ID), amountE8s, "fee", paymentBlock)) {
                case (#Err(error)) {
                    ignore putMainerTransferFailure({ pending with failureReason = FEE_STAYED_MESSAGE # error });
                };
                case (#Ok(blockIndex)) {
                    marketplaceMainerTransferFailuresStorage.delete(pending.transactionId);
                    if (amountE8s <= MAX_NOTIFIED_FEE_E8S) {
                        await notifyTreasury(Nat64.fromNat(blockIndex), amountE8s);
                    };
                };
            };
        } catch (e) {
            D.print("GameState: sendMarketplaceFee - " # Error.message(e));
        };
    };

    // Marketplace functionality to sell and buy mAIners
    var mainerMarketplaceTransactionsCounter : Nat = 0;
    private func getNextMainerMarketplaceTransactionId() : Nat {
        mainerMarketplaceTransactionsCounter := mainerMarketplaceTransactionsCounter + 1;
        return mainerMarketplaceTransactionsCounter;
    };

    // When a mAIner owner lists a mAIner on the marketplace for selling, the mAIner is approved for the sale and added to the listings data structures
    var marketplaceListedMainerAgentsStorageStable : [(Text, Types.MainerMarketplaceListing)] = [];
    transient var marketplaceListedMainerAgentsStorage : HashMap.HashMap<Text, Types.MainerMarketplaceListing> = HashMap.HashMap(0, Text.equal, Text.hash);
    var userToMarketplaceListedMainersStorageStable : [(Principal, List.List<Types.MainerMarketplaceListing>)] = [];
    transient var userToMarketplaceListedMainersStorage : HashMap.HashMap<Principal, List.List<Types.MainerMarketplaceListing>> = HashMap.HashMap(0, Principal.equal, Principal.hash);

    // When a buyer starts the buying process of a listed mAIner, the mAIner is reserved (thus added to the data structures) and while reserved removed from the listings
    var marketplaceReservedMainerAgentsStorageStable : [(Text, Types.MainerMarketplaceListing)] = [];
    transient var marketplaceReservedMainerAgentsStorage : HashMap.HashMap<Text, Types.MainerMarketplaceListing> = HashMap.HashMap(0, Text.equal, Text.hash);
    var userToMarketplaceReservedMainerStorageStable : [(Principal, Types.MainerMarketplaceListing)] = [];
    transient var userToMarketplaceReservedMainerStorage : HashMap.HashMap<Principal, Types.MainerMarketplaceListing> = HashMap.HashMap(0, Principal.equal, Principal.hash);
    
    // Non-stable: Timer IDs for marketplace reservations (2 minute expiry)
    transient var marketplaceReservationTimers : HashMap.HashMap<Text, Timer.TimerId> = HashMap.HashMap(0, Text.equal, Text.hash);
    let MARKETPLACE_RESERVATION_TIMEOUT_SECONDS : Nat = 120; // 2 minutes
    transient let RESERVATION_CHECK_SECONDS : Nat = 30;
    transient let RESERVATION_COUNT_WINDOW_NS : Int = 3_600_000_000_000; // 1 hour
    transient let MAX_RESERVATIONS_WITHOUT_PURCHASE : Nat = 3;
    // When each account reserved a mAIner in the last hour, latest first, without the reservations that ended in a sale
    transient let reservationsWithoutPurchase : HashMap.HashMap<Principal, List.List<Int>> = HashMap.HashMap(0, Principal.equal, Principal.hash);

    private func recentReservations(buyer : Principal) : List.List<Int> {
        let since = Time.now() - RESERVATION_COUNT_WINDOW_NS;
        List.filter<Int>(Option.get(reservationsWithoutPurchase.get(buyer), List.nil<Int>()), func(time) { time > since });
    };

    private func countReservation(buyer : Principal) {
        reservationsWithoutPurchase.put(buyer, List.push(Time.now(), recentReservations(buyer)));
        // Accounts without a recent one are not kept
        for (account in Iter.toArray(reservationsWithoutPurchase.keys()).vals()) {
            if (List.isNil(recentReservations(account))) { reservationsWithoutPurchase.delete(account) };
        };
    };

    private func forgetLatestReservation(buyer : Principal) {
        switch (reservationsWithoutPurchase.get(buyer)) {
            case (?(?(_, earlier))) { reservationsWithoutPurchase.put(buyer, earlier) };
            case (_) {};
        };
    };

    // Ends the reservation when the buyer no longer has the ICP to pay for it. The buyer has paid one ledger fee by
    // then, for the approval. A purchase ends the reservation itself, and no answer from the ledger changes nothing.
    // The expiry timer tells this reservation from a later one of the same mAIner.
    private func checkReservationLater<system>(entry : Types.MainerMarketplaceListing, buyer : Principal, expiryTimer : Timer.TimerId) {
        func isStillReserved() : Bool {
            marketplaceReservationTimers.get(entry.address) == ?expiryTimer and not isMarketplacePurchaseRunning(entry.address);
        };
        ignore Timer.setTimer<system>(
            #seconds RESERVATION_CHECK_SECONDS,
            func () : async () {
                if (not isStillReserved()) { return };
                let canPay : Bool = try {
                    (await ICP_LEDGER_ACTOR.icrc1_balance_of({ owner = buyer; subaccount = null })) >= entry.priceE8S + ICP_LEDGER_FEE_E8S;
                } catch (e) {
                    D.print("GameState: checkReservationLater - no answer from the ledger: " # Error.message(e));
                    true;
                };
                if (not isStillReserved()) { return };
                if (canPay) {
                    checkReservationLater<system>(entry, buyer, expiryTimer);
                } else {
                    ignore removeMarketplaceReservedMainer(entry.address);
                };
            }
        );
    };

    // Marketplace sales history for statistics
    var marketplaceSalesHistoryStable : [Types.MarketplaceSale] = [];
    transient var marketplaceSalesHistory : Buffer.Buffer<Types.MarketplaceSale> = Buffer.Buffer<Types.MarketplaceSale>(0);

    // CRUD helper functions for listings
    private func putMarketplaceListedMainer(entry : Types.MainerMarketplaceListing) : Types.MainerMarketplaceListing {
        marketplaceListedMainerAgentsStorage.put(entry.address, entry);
        switch (getMarketplaceListedMainersForUser(entry.listedBy)) {
            case (null) {
                // first entry
                let userCanistersList : List.List<Types.MainerMarketplaceListing> = List.make<Types.MainerMarketplaceListing>(entry);
                userToMarketplaceListedMainersStorage.put(entry.listedBy, userCanistersList);
            };
            case (?userCanistersList) { 
                //existing list, add entry to it
                // Deduplicate (based on address)
                let filteredUserCanistersList : List.List<Types.MainerMarketplaceListing> = List.filter(userCanistersList, func(listEntry: Types.MainerMarketplaceListing) : Bool { listEntry.address != entry.address });
                let updatedUserCanistersList : List.List<Types.MainerMarketplaceListing> = List.push<Types.MainerMarketplaceListing>(entry, filteredUserCanistersList);
                userToMarketplaceListedMainersStorage.put(entry.listedBy, updatedUserCanistersList);
            }; 
        };
        return entry;
    };

    private func getMarketplaceListedMainer(canisterAddress : Text) : ?Types.MainerMarketplaceListing {
        switch (marketplaceListedMainerAgentsStorage.get(canisterAddress)) {
            case (null) { return null; };
            case (?canisterEntry) { return ?canisterEntry; };
        };
    };

    private func removeMarketplaceListedMainer(canisterAddress : Text) : Bool {
        switch (marketplaceListedMainerAgentsStorage.get(canisterAddress)) {
            case (null) { return false; };
            case (?canisterEntry) {
                let removeResult = marketplaceListedMainerAgentsStorage.remove(canisterAddress);
                switch (getMarketplaceListedMainersForUser(canisterEntry.listedBy)) {
                    case (null) {
                        // this should not happen
                    };
                    case (?userCanistersList) { 
                        //existing list, remove entry
                        let filteredUserCanistersList : List.List<Types.MainerMarketplaceListing> = List.filter(userCanistersList, func(listEntry: Types.MainerMarketplaceListing) : Bool { listEntry.address != canisterEntry.address });
                        let result = userToMarketplaceListedMainersStorage.put(canisterEntry.listedBy, filteredUserCanistersList);
                    }; 
                };
                return true;
            };
        };
    };

    private func getMarketplaceListedMainersForUser(userId : Principal) : ?List.List<Types.MainerMarketplaceListing> {
        switch (userToMarketplaceListedMainersStorage.get(userId)) {
            case (null) { return null; };
            case (?userCanistersList) { return ?userCanistersList; };
        };
    };

    private func getAllMarketplaceListedMainers() : [Types.MainerMarketplaceListing] {
        var mainerAgents : List.List<Types.MainerMarketplaceListing> = List.nil<Types.MainerMarketplaceListing>();
        for (userMainerAgentsList in userToMarketplaceListedMainersStorage.vals()) {
            mainerAgents := List.append<Types.MainerMarketplaceListing>(userMainerAgentsList, mainerAgents);    
        };
        return List.toArray(mainerAgents);
    };

    private func getNumberMarketplaceListedMainers(mainerType : Types.MainerAgentCanisterType) : Nat {
        switch (mainerType) {
            case (#Own) {
                let iter = marketplaceListedMainerAgentsStorage.vals();
                let mappedIter = Iter.filter(iter, func (mainerEntry : Types.MainerMarketplaceListing) : Bool {
                    switch (mainerEntry.mainerType) {
                        case (#Own) { return true; };
                        case (#ShareAgent) { return false; };
                        case (_) { return false; }
                    };
                });
                return Iter.size(mappedIter);
            };
            case (#ShareAgent) {
                let iter = marketplaceListedMainerAgentsStorage.vals();
                let mappedIter = Iter.filter(iter, func (mainerEntry : Types.MainerMarketplaceListing) : Bool {
                    switch (mainerEntry.mainerType) {
                        case (#Own) { return false; };
                        case (#ShareAgent) { return true; };
                        case (_) { return false; }
                    };
                });
                return Iter.size(mappedIter);                
            };
            case (_) { return 0; }
        };
    };

    // CRUD helper functions for reservations
    private func putMarketplaceReservedMainer<system>(entry : Types.MainerMarketplaceListing) : Bool {
        // Check that entry is in listings and isn't reserved already
        switch (getMarketplaceListedMainer(entry.address)) {
            case (null) {
                return false;
            };
            case (?listedEntry) {
                switch (marketplaceReservedMainerAgentsStorage.get(entry.address)) {
                    case (null) {
                        // Continue
                    };
                    case (?reservedEntry) { 
                        return false;                        
                    }; 
                };
            }; 
        };
        // Sanity check on entry 
        switch (entry.reservedBy) {
            case (null) {
                return false;
            };
            case (?reservingUserPrincipal) {
                // Reserve the mAIner and remove it from listings
                marketplaceReservedMainerAgentsStorage.put(entry.address, entry);
                userToMarketplaceReservedMainerStorage.put(reservingUserPrincipal, entry);
                switch (removeMarketplaceListedMainer(entry.address)) {
                    case (true) {
                        // Set a timer to automatically unreserve if purchase isn't completed within timeout period
                        let timerId = Timer.setTimer<system>(
                            #seconds MARKETPLACE_RESERVATION_TIMEOUT_SECONDS,
                            func () : async () {
                                // Timer expired - unreserve the mAIner and put it back as a listing.
                                // A running purchase ends the reservation itself.
                                if (not isMarketplacePurchaseRunning(entry.address)) {
                                    ignore removeMarketplaceReservedMainer(entry.address);
                                };
                                // Clean up timer reference
                                ignore marketplaceReservationTimers.remove(entry.address);
                            }
                        );
                        marketplaceReservationTimers.put(entry.address, timerId);
                        checkReservationLater<system>(entry, reservingUserPrincipal, timerId);
                        return true;
                    };
                    case (false) { 
                        // Revert reservation changes
                        let removeResult = marketplaceReservedMainerAgentsStorage.remove(entry.address);
                        let removeResult2 = userToMarketplaceReservedMainerStorage.remove(reservingUserPrincipal);
                        return false;                
                    }; 
                };
            }; 
        };
    };

    private func getMarketplaceReservedMainer(canisterAddress : Text) : ?Types.MainerMarketplaceListing {
        switch (marketplaceReservedMainerAgentsStorage.get(canisterAddress)) {
            case (null) { return null; };
            case (?canisterEntry) { return ?canisterEntry; };
        };
    };

    private func removeMarketplaceReservedMainer(canisterAddress : Text) : Bool {
        // If the reservation (still) exists, remove it and put the entry back up as a listing
        // IMPORTANT: This is called by the timer callback, which may race with sale completion
        switch (marketplaceReservedMainerAgentsStorage.get(canisterAddress)) {
            case (null) { 
                D.print("GameState: removeMarketplaceReservedMainer - no reservation found for: "# debug_show(canisterAddress));
                return false; 
            };
            case (?canisterEntry) {
                // Cancel the reservation timer if it exists
                switch (marketplaceReservationTimers.get(canisterAddress)) {
                    case (?timerId) {
                        Timer.cancelTimer(timerId);
                        ignore marketplaceReservationTimers.remove(canisterAddress);
                    };
                    case (null) {};
                };
                
                let removeResult = marketplaceReservedMainerAgentsStorage.remove(canisterAddress);
                // Every user entry for this mAIner, whoever holds it
                for ((user, userEntry) in Iter.toArray(userToMarketplaceReservedMainerStorage.entries()).vals()) {
                    if (userEntry.address == canisterAddress) {
                        userToMarketplaceReservedMainerStorage.delete(user);
                    };
                };
                
                // CRITICAL FIX: Before re-listing, verify the original seller still owns the mAIner
                // This prevents re-listing a mAIner that was already sold (race condition with timer)
                switch (getMainerAgentCanister(canisterAddress)) {
                    case (null) {
                        // mAIner no longer exists in our records - don't re-list
                        D.print("GameState: removeMarketplaceReservedMainer - mAIner not found in canister storage, not re-listing: "# debug_show(canisterAddress));
                        return true;
                    };
                    case (?mainerInfo) {
                        // Check if the original seller (listedBy) still owns the mAIner
                        if (mainerInfo.ownedBy != canisterEntry.listedBy) {
                            // Ownership has changed - the sale already completed, don't re-list!
                            D.print("GameState: removeMarketplaceReservedMainer - ownership changed from "# debug_show(canisterEntry.listedBy) #" to "# debug_show(mainerInfo.ownedBy) #", not re-listing");
                            return true;
                        };
                        
                        // Seller still owns it - safe to re-list
                        D.print("GameState: removeMarketplaceReservedMainer - re-listing mAIner: "# debug_show(canisterAddress));
                        let newListingEntry = {
                            address : Types.CanisterAddress = canisterEntry.address;
                            mainerType: Types.MainerAgentCanisterType = canisterEntry.mainerType;
                            listedTimestamp : Nat64 = canisterEntry.listedTimestamp;
                            listedBy : Principal = canisterEntry.listedBy;
                            priceE8S : Nat = canisterEntry.priceE8S;
                            reservedBy : ?Principal = null; // Only change
                        };
                        let result = putMarketplaceListedMainer(newListingEntry); 
                        return true;
                    };
                };
            };
        };
    };

    private func getMarketplaceReservedMainerForUser(userId : Principal) : ?Types.MainerMarketplaceListing {
        switch (userToMarketplaceReservedMainerStorage.get(userId)) {
            case (null) { return null; };
            case (?userCanisterEntry) { return ?userCanisterEntry; };
        };
    };

    // Native mAIner marketplace endpoints (not NFT compatible)
    public query (msg) func getUserMarketplaceMainerListings() : async Types.MainerMarketplaceListingsResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        switch (getMarketplaceListedMainersForUser(msg.caller)) {
            case (null) { return #Ok([]); };
            case (?userCanistersList) {
                return #Ok(List.toArray(userCanistersList));
            };
        };
    };

    // Get user's current reservation (if any)
    public query (msg) func getUserMarketplaceReservation() : async ?Types.MainerMarketplaceListing {
        if (Principal.isAnonymous(msg.caller)) {
            return null;
        };
        return getMarketplaceReservedMainerForUser(msg.caller);
    };

    // Admin: Check if a specific mAIner is in reserved storage (for debugging)
    public query (msg) func isMainerReservedOnMarketplaceAdmin(mainerAddress : Text) : async Bool {
        if (Principal.isAnonymous(msg.caller)) {
            return false;
        };
        if (not Principal.isController(msg.caller)) {
            return false;
        };
        
        switch (marketplaceReservedMainerAgentsStorage.get(mainerAddress)) {
            case (null) { return false; };
            case (?_) { return true; };
        };
    };

    // Admin function to clear all marketplace reservations
    // This is useful if reservations get stuck due to timer issues or data corruption
    public shared (msg) func clearMarketplaceReservationsAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        var clearedCount : Nat = 0;
        
        // Return the reserved mAIners to the listings, except those that are being bought right now
        for (address in Iter.toArray(marketplaceReservedMainerAgentsStorage.keys()).vals()) {
            if (not isMarketplacePurchaseRunning(address)) {
                ignore removeMarketplaceReservedMainer(address);
                clearedCount += 1;
            };
        };

        // Remove user entries that no reservation belongs to
        for ((user, userEntry) in Iter.toArray(userToMarketplaceReservedMainerStorage.entries()).vals()) {
            if (getMarketplaceReservedMainer(userEntry.address) == null) {
                userToMarketplaceReservedMainerStorage.delete(user);
            };
        };
        
        let authRecord = { auth = "Cleared " # Nat.toText(clearedCount) # " marketplace reservations" };
        return #Ok(authRecord);
    };

    public query (msg) func getMarketplaceMainerListings() : async Types.MainerMarketplaceListingsResult {
        // Retrieve all mAIner marketplace listings
        return #Ok(getAllMarketplaceListedMainers());
    };

    public query func getMarketplaceSalesStats() : async Types.MarketplaceStats {
        // Calculate stats from sales history
        var totalVolumeE8S : Nat = 0;
        var buyersSet = HashMap.HashMap<Principal, Bool>(0, Principal.equal, Principal.hash);
        var sellersSet = HashMap.HashMap<Principal, Bool>(0, Principal.equal, Principal.hash);
        var tradersSet = HashMap.HashMap<Principal, Bool>(0, Principal.equal, Principal.hash); // Combined unique traders

        for (sale in marketplaceSalesHistory.vals()) {
            totalVolumeE8S += sale.priceE8S;
            buyersSet.put(sale.buyer, true);
            sellersSet.put(sale.seller, true);
            // Add both to traders set (automatically deduplicated by HashMap)
            tradersSet.put(sale.buyer, true);
            tradersSet.put(sale.seller, true);
        };

        return {
            totalSales = marketplaceSalesHistory.size();
            totalVolumeE8S = totalVolumeE8S;
            uniqueBuyers = buyersSet.size();
            uniqueSellers = sellersSet.size();
            uniqueTraders = tradersSet.size(); // True unique count (buyers OR sellers)
        };
    };

    // Admin function to get all marketplace transactions
    public query (msg) func getMarketplaceSalesAdmin() : async Types.MarketplaceTransactionsResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };

        return #Ok(Buffer.toArray(marketplaceSalesHistory));
    };

    // Get user's marketplace transaction history (buys and sells)
    public query (msg) func getUserMarketplaceTransactionHistory() : async Types.MarketplaceTransactionHistoryResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };

        var purchases : List.List<Types.MarketplaceSale> = List.nil<Types.MarketplaceSale>();
        var sales : List.List<Types.MarketplaceSale> = List.nil<Types.MarketplaceSale>();

        for (sale in marketplaceSalesHistory.vals()) {
            if (Principal.equal(sale.buyer, msg.caller)) {
                purchases := List.push(sale, purchases);
            };
            if (Principal.equal(sale.seller, msg.caller)) {
                sales := List.push(sale, sales);
            };
        };

        return #Ok({
            purchases = List.toArray(purchases);
            sales = List.toArray(sales);
        });
    };

    // The entry to reserve, when this buyer may reserve this mAIner now
    private func getReservableMainer(address : Text, buyer : Principal) : Types.MainerMarketplaceReservationResult {
        if (not MARKETPLACE_OPEN) {
            return #Err(#Other(MARKETPLACE_CLOSED_MESSAGE));
        };
        // Verify user doesn't have a reservation yet
        switch (getMarketplaceReservedMainerForUser(buyer)) {
            case (null) {};
            case (?userCanisterEntry) {
                D.print("GameState: getReservableMainer - caller already has a reservation: "# debug_show(userCanisterEntry));
                return #Err(#Unauthorized);
            };
        };
        if (isMarketplacePurchaseRunning(address)) {
            return #Err(#Other(PURCHASE_RUNNING_MESSAGE));
        };
        // Verify mAIner is not reserved
        switch (getMarketplaceReservedMainer(address)) {
            case (null) {};
            case (?canisterEntry) {
                D.print("GameState: getReservableMainer - mAIner is already reserved: "# debug_show(canisterEntry));
                return #Err(#Unauthorized);
            };
        };
        if (List.size(recentReservations(buyer)) >= MAX_RESERVATIONS_WITHOUT_PURCHASE) {
            return #Err(#Other("You reserved " # Nat.toText(MAX_RESERVATIONS_WITHOUT_PURCHASE) # " mAIners in the last hour without buying them. Please try again later"));
        };
        // Verify mAIner is listed
        switch (getMarketplaceListedMainer(address)) {
            case (null) {
                D.print("GameState: getReservableMainer - mAIner is not listed: "# debug_show(address));
                return #Err(#Unauthorized);
            };
            case (?canisterEntry) { return #Ok({ canisterEntry with reservedBy = ?buyer }); };
        };
    };

    public shared (msg) func reserveMarketplaceListedMainer<system>(reservationInput : Types.MainerMarketplaceReservationInput) : async Types.MainerMarketplaceReservationResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        D.print("GameState: reserveMarketplaceListedMainer - called by: "# debug_show(msg.caller));
        D.print("GameState: reserveMarketplaceListedMainer - reservationInput: "# debug_show(reservationInput));
        switch (getReservableMainer(reservationInput.address, msg.caller)) {
            case (#Err(error)) { return #Err(error); };
            case (#Ok(_)) {};
        };
        let buyerBalance : Nat = try {
            await ICP_LEDGER_ACTOR.icrc1_balance_of({ owner = msg.caller; subaccount = null });
        } catch (e) {
            return #Err(#Other("Couldn't read your balance from the ledger: " # Error.message(e)));
        };
        // Anything can have changed while the ledger answered
        switch (getReservableMainer(reservationInput.address, msg.caller)) {
            case (#Err(error)) { return #Err(error); };
            case (#Ok(newEntry)) {
                // The approval and the payment each cost a ledger fee
                if (buyerBalance < newEntry.priceE8S + 2 * ICP_LEDGER_FEE_E8S) {
                    return #Err(#Other("You need the price and two ledger fees in your account to reserve this mAIner"));
                };
                if (not putMarketplaceReservedMainer<system>(newEntry)) {
                    return #Err(#FailedOperation);
                };
                countReservation(msg.caller);
                D.print("GameState: reserveMarketplaceListedMainer - reserved mAIner: "# debug_show(newEntry));
                return #Ok(newEntry);
            };
        };
    };

    public query (msg) func confirmUserMarketplaceMainerReservation(reservationInput : Types.MainerMarketplaceReservationInput) : async Types.MainerMarketplaceReservationResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        switch (getMarketplaceReservedMainerForUser(msg.caller)) {
            case (null) { 
                return #Err(#Unauthorized);
            };
            case (?userCanisterEntry) {
                if (userCanisterEntry.address == reservationInput.address) {
                    return #Ok(userCanisterEntry);
                };
                return #Err(#Unauthorized);
            };
        };
    };

    public shared (msg) func cancelMarketplaceReservation(reservationInput : Types.MainerMarketplaceReservationInput) : async Types.StatusCodeRecordResult {
        // Allow the original seller OR the buyer who reserved it to cancel the reservation
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        
        // Check if mAIner is reserved
        switch (getMarketplaceReservedMainer(reservationInput.address)) {
            case (null) { 
                return #Err(#Unauthorized); // Not reserved
            };
            case (?reservedEntry) {
                // Allow either the seller OR the buyer who reserved it to cancel
                let isSeller = reservedEntry.listedBy == msg.caller;
                let isBuyer = switch (reservedEntry.reservedBy) {
                    case (null) { false };
                    case (?buyer) { buyer == msg.caller };
                };
                
                if (not isSeller and not isBuyer) {
                    return #Err(#Unauthorized);
                };
                
                if (isMarketplacePurchaseRunning(reservationInput.address)) {
                    return #Err(#Other(PURCHASE_RUNNING_MESSAGE));
                };

                // Remove the reservation and put it back as a listing
                switch (removeMarketplaceReservedMainer(reservationInput.address)) {
                    case (true) {
                        return #Ok({ status_code = 200; });
                    };
                    case (false) {
                        return #Err(#Unauthorized);
                    };
                };
            };
        };
    };

    // ---------------------------------------------------------------------------------------
    // Cycles for dApps: a dApp pays ICP with buyCycles and GameState sends it cycles, from its own
    // balance first, as for mAIner top-ups. The ICP is pulled into CYCLES_SALES_SUBACCOUNT and every
    // transfer out of it goes straight to the CMC, the treasury or the team. Nothing may land in the
    // default account: that one is for the mAIner payments.

    transient let CYCLES_LEDGER_ACTOR = Types.CyclesLedger_Actor;
    transient let CYCLES_SALES_SUBACCOUNT : Blob = Blob.fromArray(Array.tabulate<Nat8>(32, func(i : Nat) : Nat8 { if (i == 0) { 0xAE } else { 0 } }));
    // First byte of the icrc1_memo of a buyCycles payment, followed by the recipient's owner
    transient let MEMO_BUY_CYCLES_MARKER : Nat8 = 0xAE;

    transient let ICP_LEDGER_FEE_E8S : Nat = 10_000;
    // The same caps as disburseIncomingFundsToTreasury and disburseIncomingFundsToTeam
    transient let MAX_CYCLES_SALE_TREASURY_E8S : Nat = 10 * 100_000_000;
    transient let MAX_CYCLES_SALE_TEAM_E8S : Nat = 100 * 100_000_000;

    var CYCLES_RECIPIENT_ACCESS : Types.CyclesRecipientAccess = #Whitelist;
    var PAUSE_CYCLES_TOPUP : Bool = true;
    var MIN_CYCLES_TOPUP_E8S : Nat = 10_000_000; // 0.1 ICP
    var MAX_CYCLES_TOPUP_E8S : Nat = 10 * 100_000_000; // 10 ICP
    // Bounds for setCyclesTopupLimitsAdmin; maxCyclesTopupE8s also applies the treasury cap
    transient let MAX_CYCLES_TOPUP_LIMIT_E8S : Nat = MAX_CYCLES_SALE_TEAM_E8S;
    transient let MIN_CYCLES_TOPUP_LIMIT_E8S : Nat = 1_000_000;

    var cyclesTopupStats : Types.CyclesTopupStats = { topUps = 0; icpPaidE8s = 0; cyclesSold = 0 };
    var icpXdrRate : CMC.IcpXdrConversionRate = { xdr_permyriad_per_icp = 0; timestamp_seconds = 0 };

    // Stable Tries, so the upgrade hooks don't need to change
    var cyclesRecipients : Trie.Trie<Text, Types.CyclesRecipientEntry> = Trie.empty();
    var cyclesSales : Trie.Trie<Text, Types.CyclesSale> = Trie.empty();
    var closedCyclesSales : Trie.Trie<Text, Types.ClosedCyclesSale> = Trie.empty();

    private func cyclesTrieKey(key : Text) : Trie.Key<Text> {
        { hash = Text.hash(key); key };
    };

    private func getCyclesRecipientEntry(key : Text) : ?Types.CyclesRecipientEntry {
        Trie.find(cyclesRecipients, cyclesTrieKey(key), Text.equal);
    };

    private func putCyclesRecipientEntry(key : Text, entry : Types.CyclesRecipientEntry) {
        cyclesRecipients := Trie.put(cyclesRecipients, cyclesTrieKey(key), Text.equal, entry).0;
    };

    private func getCyclesSale(paymentTransactionBlockId : Nat64) : ?Types.CyclesSale {
        Trie.find(cyclesSales, cyclesTrieKey(Nat64.toText(paymentTransactionBlockId)), Text.equal);
    };

    private func putCyclesSale(sale : Types.CyclesSale) {
        let updated = { sale with updatedAt = Nat64.fromNat(Int.abs(Time.now())) };
        cyclesSales := Trie.put(cyclesSales, cyclesTrieKey(Nat64.toText(sale.paymentTransactionBlockId)), Text.equal, updated).0;
    };

    private func removeCyclesSale(paymentTransactionBlockId : Nat64) {
        cyclesSales := Trie.remove(cyclesSales, cyclesTrieKey(Nat64.toText(paymentTransactionBlockId)), Text.equal).0;
    };

    private func cyclesSaleCutE8s(amountE8s : Nat) : Nat {
        amountE8s * protocolOperationFeesCut / 100;
    };

    // The subaccount pays the ledger fee of each transfer out of it: to the team or the CMC, and
    // to the treasury when there is a cut
    private func cyclesSaleRestE8s(amountE8s : Nat) : Nat {
        let cut = cyclesSaleCutE8s(amountE8s);
        let ledgerFees = if (cut > 0) { 2 * ICP_LEDGER_FEE_E8S } else { ICP_LEDGER_FEE_E8S };
        amountE8s - Nat.min(amountE8s, cut + ledgerFees);
    };

    // 1 XDR buys 1T cycles; the CMC rate is in permyriad (1/10000) XDR per ICP
    private func icpToCycles(e8s : Nat, xdrPermyriadPerIcp : Nat64) : Nat {
        e8s * Nat64.toNat(xdrPermyriadPerIcp) * Constants.CYCLES_TRILLION / (10_000 * 100_000_000);
    };

    // A null subaccount and 32 zero bytes are the same account, so they share a key
    private func cyclesRecipientKey(recipient : Types.CyclesRecipient) : Text {
        switch (recipient) {
            case (#Canister(canisterId)) { "c:" # Principal.toText(canisterId) };
            case (#Account({ owner; subaccount })) {
                let subaccountHex = switch (subaccount) {
                    case (null) { "" };
                    case (?bytes) {
                        let subaccountBytes = Blob.toArray(bytes);
                        if (Array.find<Nat8>(subaccountBytes, func(b : Nat8) : Bool { b != 0 }) == null) { "" } else { Utils.bytesToText(subaccountBytes) };
                    };
                };
                "a:" # Principal.toText(owner) # ":" # subaccountHex;
            };
        };
    };

    private func cyclesRecipientOwner(recipient : Types.CyclesRecipient) : Principal {
        switch (recipient) {
            case (#Canister(canisterId)) { canisterId };
            case (#Account({ owner })) { owner };
        };
    };

    private func checkCyclesRecipientAllowed(recipient : Types.CyclesRecipient) : ?Types.ApiError {
        switch (recipient) {
            case (#Canister(canisterId)) {
                // A canister id is 10 bytes ending in 0x01; this also rules out the anonymous principal and aaaaa-aa
                let bytes = Blob.toArray(Principal.toBlob(canisterId));
                if (bytes.size() != 10 or bytes[9] != 0x01 or Principal.equal(canisterId, Principal.fromActor(this))) {
                    return ?#Other(Principal.toText(canisterId) # " is not a canister that can receive cycles");
                };
            };
            case (#Account({ owner; subaccount })) {
                if (Principal.isAnonymous(owner) or Principal.equal(owner, Principal.fromActor(this))) {
                    return ?#Other(Principal.toText(owner) # " can't own a cycles ledger account that receives cycles");
                };
                switch (subaccount) {
                    case (?bytes) {
                        if (bytes.size() != 32) {
                            return ?#Other("A subaccount must be 32 bytes");
                        };
                    };
                    case (null) {};
                };
            };
        };
        if (getMainerAgentCanister(Principal.toText(cyclesRecipientOwner(recipient))) != null) {
            return ?#Other("Top up a mAIner with topUpCyclesForAnyMainerAgent");
        };
        return null;
    };

    private func checkCyclesRecipient(recipient : Types.CyclesRecipient) : ?Types.ApiError {
        switch (checkCyclesRecipientAllowed(recipient)) {
            case (?error) { return ?error; };
            case (null) {};
        };
        // A disabled canister can't get cycles through a cycles ledger account it owns either
        switch (recipient) {
            case (#Account({ owner })) {
                switch (getCyclesRecipientEntry(cyclesRecipientKey(#Canister(owner)))) {
                    case (?canisterEntry) {
                        if (not canisterEntry.enabled) {
                            return ?#Other("Cycles recipient " # cyclesRecipientKey(#Canister(owner)) # " is disabled");
                        };
                    };
                    case (null) {};
                };
            };
            case (#Canister(_)) {};
        };
        let key = cyclesRecipientKey(recipient);
        switch (getCyclesRecipientEntry(key), CYCLES_RECIPIENT_ACCESS) {
            case (?entry, _) {
                if (not entry.enabled) {
                    return ?#Other("Cycles recipient " # key # " is disabled");
                };
            };
            case (null, #Whitelist) {
                return ?#Other("Cycles recipient " # key # " is not whitelisted");
            };
            case (null, #Open) {};
        };
        return null;
    };

    private func maxCyclesTopupE8s() : Nat {
        if (protocolOperationFeesCut == 0) { return MAX_CYCLES_TOPUP_E8S };
        Nat.min(MAX_CYCLES_TOPUP_E8S, MAX_CYCLES_SALE_TREASURY_E8S * 100 / protocolOperationFeesCut);
    };

    private func checkCyclesTopupAmount(amountE8s : Nat) : ?Types.ApiError {
        if (amountE8s < MIN_CYCLES_TOPUP_E8S or amountE8s > maxCyclesTopupE8s() or cyclesSaleRestE8s(amountE8s) == 0) {
            return ?#Other("The amount must be between " # Nat.toText(MIN_CYCLES_TOPUP_E8S) # " and " # Nat.toText(maxCyclesTopupE8s()) # " e8s");
        };
        return null;
    };

    private func checkBuyCycles(caller : Principal, buyInput : Types.BuyCyclesInput) : ?Types.ApiError {
        if ((PAUSE_PROTOCOL or PAUSE_CYCLES_TOPUP) and not Principal.isController(caller)) {
            return ?#Other("Cycles top-ups are currently paused");
        };
        switch (checkCyclesRecipient(buyInput.recipient)) {
            case (?error) { ?error };
            case (null) { checkCyclesTopupAmount(buyInput.amountE8s) };
        };
    };

    // Before any payment is taken: a canister that doesn't exist rejects a deposit of 0 cycles
    private func probeCyclesRecipient(recipient : Types.CyclesRecipient) : async* ?Types.ApiError {
        switch (recipient) {
            case (#Canister(canisterId)) {
                try {
                    await IC0.deposit_cycles({ canister_id = canisterId });
                } catch (e) {
                    return ?#Other("Canister " # Principal.toText(canisterId) # " can't receive cycles: " # Error.message(e));
                };
            };
            case (#Account(_)) {};
        };
        return null;
    };

    private func refreshIcpXdrRate() : async* ?Types.ApiError {
        try {
            icpXdrRate := (await CMC_ACTOR.get_icp_xdr_conversion_rate()).data;
            return null;
        } catch (e) {
            return ?#Other("Couldn't get the ICP/XDR rate from the CMC: " # Error.message(e));
        };
    };

    // A rejected call refunds its cycles
    private func deliverCycles(recipient : Types.CyclesRecipient, cycles : Nat) : async* ?Text {
        try {
            Cycles.add<system>(cycles);
            switch (recipient) {
                case (#Canister(canisterId)) {
                    await IC0.deposit_cycles({ canister_id = canisterId });
                };
                case (#Account(account)) {
                    ignore await CYCLES_LEDGER_ACTOR.deposit({ to = account; memo = null });
                };
            };
            return null;
        } catch (e) {
            return ?("Delivering the cycles failed: " # Error.message(e));
        };
    };

    private func transferFromCyclesSales(to : TokenLedger.Account, amountE8s : Nat, memo : ?Blob) : async* Types.Result<Nat64, Text> {
        try {
            switch (await ICP_LEDGER_ACTOR.icrc1_transfer({ to; fee = null; memo; from_subaccount = ?CYCLES_SALES_SUBACCOUNT; created_at_time = null; amount = amountE8s })) {
                case (#Ok(blockIndex)) { return #Ok(Nat64.fromNat(blockIndex)); };
                case (#Err(error)) { return #Err(debug_show(error)); };
            };
        } catch (e) {
            return #Err(Error.message(e));
        };
    };

    // A self-call that GameState answers promptly; the Treasury call inside is bounded, so a Treasury
    // that never answers can't keep GameState from stopping for more than its timeout
    private func notifyTreasury(blockIndex : Nat64, amountE8s : Nat) : async () {
        let Treasury_Actor : Types.TreasuryCanister_Actor = actor (TREASURY_CANISTER_ID);
        try {
            ignore await (with timeout = 300) Treasury_Actor.notifyDisbursement({ transactionId = blockIndex; disbursementAmount = amountE8s });
        } catch (e) {
            D.print("GameState: notifyTreasury - Failed to notify treasury canister: " # Error.message(e));
        };
    };

    private func payTreasuryFromCyclesSales(amountE8s : Nat) : async* ?Text {
        if (not DISBURSE_FUNDS_TO_TREASURY) {
            return ?"Disbursing to the treasury is off";
        };
        if (amountE8s > MAX_CYCLES_SALE_TREASURY_E8S) {
            return ?("The treasury cut " # Nat.toText(amountE8s) # " is above the disbursement cap");
        };
        switch (await* transferFromCyclesSales({ owner = Principal.fromText(TREASURY_CANISTER_ID); subaccount = null }, amountE8s, null)) {
            case (#Err(error)) { return ?("Treasury transfer failed: " # error); };
            case (#Ok(blockIndex)) {
                // Not awaited, so the buyer never waits on the Treasury
                try {
                    ignore notifyTreasury(blockIndex, amountE8s);
                } catch (e) {
                    D.print("GameState: payTreasuryFromCyclesSales - Failed to notify treasury canister: " # Error.message(e));
                };
                return null;
            };
        };
    };

    private func payTeamFromCyclesSales(amountE8s : Nat, paymentTransactionBlockId : Nat64) : async* ?Text {
        if (not DISBURSE_FUNDS_TO_TEAM) {
            return ?"Disbursing to the team is off";
        };
        switch (await* transferToTeamFromCyclesSales(amountE8s, paymentTransactionBlockId)) {
            case (#Ok(_)) { null };
            case (#Err(error)) { ?error };
        };
    };

    private func transferToTeamFromCyclesSales(amountE8s : Nat, memo : Nat64) : async* Types.Result<Nat64, Text> {
        if (amountE8s > MAX_CYCLES_SALE_TEAM_E8S) {
            return #Err("The team amount " # Nat.toText(amountE8s) # " is above the disbursement cap");
        };
        if (Utils.bytesToText(Blob.toArray(TEAM_WALLET_ADDRESS)) != TEAM_WALLET_ICP_NATIVE_ACCOUNT_IDENTIFIER) {
            return #Err("Team wallet account derivation mismatch");
        };
        try {
            switch (await ICP_LEDGER_ACTOR.transfer({ to = TEAM_WALLET_ADDRESS; fee = { e8s = Nat64.fromNat(ICP_LEDGER_FEE_E8S) }; memo; from_subaccount = ?CYCLES_SALES_SUBACCOUNT; created_at_time = null; amount = { e8s = Nat64.fromNat(amountE8s) } })) {
                case (#Ok(blockIndex)) { #Ok(blockIndex) };
                case (#Err(error)) { #Err("Team transfer failed: " # debug_show(error)) };
            };
        } catch (e) {
            #Err("Team transfer failed: " # Error.message(e));
        };
    };

    // Settles whatever is still open for a sale, in order: the CMC conversion, the delivery, the
    // treasury and the team. Stops at the first failure and keeps the record for retryCyclesSaleAdmin.
    // A settled sale is removed. async*: the first step runs in the caller's message.
    // Returns the sale as stored after the finally, or as settled when it was removed.
    private func processCyclesSale(paymentTransactionBlockId : Nat64) : async* Types.Result<Types.CyclesSale, Types.ApiError> {
        switch (await* runCyclesSaleSteps(paymentTransactionBlockId)) {
            case (#Ok(sale)) {
                switch (getCyclesSale(paymentTransactionBlockId)) {
                    case (?stored) { #Ok(stored) };
                    case (null) { #Ok({ sale with inFlight = false; updatedAt = Nat64.fromNat(Int.abs(Time.now())) }) };
                };
            };
            // A sale whose cycles were delivered is reported as delivered, even if a later step failed
            case (#Err(error)) {
                switch (getCyclesSale(paymentTransactionBlockId)) {
                    case (?stored) { if (stored.delivered) { #Ok(stored) } else { #Err(error) } };
                    case (null) { #Err(error) };
                };
            };
        };
    };

    private func runCyclesSaleSteps(paymentTransactionBlockId : Nat64) : async* Types.Result<Types.CyclesSale, Types.ApiError> {
        var sale = switch (getCyclesSale(paymentTransactionBlockId)) {
            case (null) { return #Err(#InvalidId); };
            case (?existing) { existing };
        };
        if (sale.inFlight) {
            return #Err(#Other("Cycles sale " # Nat64.toText(paymentTransactionBlockId) # " is being processed right now"));
        };
        sale := { sale with inFlight = true; lastError = null };
        putCyclesSale(sale);
        try {
            // Never below the buffer. The ICP stays in the subaccount: retry later, or close the sale.
            if (not sale.delivered and sale.source == #OwnCycles and Cycles.balance() < PROTOCOL_CYCLES_BALANCE_BUFFER + sale.cyclesOwed) {
                sale := { sale with lastError = ?"GameState's cycles balance is too low to deliver from its own balance" };
                putCyclesSale(sale);
                return #Ok(sale);
            };
            if (sale.source == #Cmc and sale.cmcBlock == null) {
                let cmcAccount : TokenLedger.Account = { owner = Principal.fromActor(CMC_ACTOR); subaccount = ?PROTOCOL_SUBACCOUNT };
                switch (await* transferFromCyclesSales(cmcAccount, sale.restE8s, ?"\54\50\55\50\00\00\00\00")) {
                    case (#Err(error)) {
                        sale := { sale with lastError = ?("CMC transfer failed: " # error) };
                        putCyclesSale(sale);
                        return #Ok(sale);
                    };
                    case (#Ok(cmcBlock)) {
                        sale := { sale with cmcBlock = ?cmcBlock };
                        putCyclesSale(sale);
                    };
                };
            };
            if (sale.cmcRefunded) {
                sale := { sale with lastError = ?"The CMC refunded the top-up: close the sale with closeCyclesSaleAdmin" };
                putCyclesSale(sale);
                return #Ok(sale);
            };
            switch (sale.source, sale.cmcBlock) {
                case (#Cmc, ?cmcBlock) {
                    if (sale.cyclesOwed == 0) {
                        let notifyError : ?Text = try {
                            switch (await CMC_ACTOR.notify_top_up({ block_index = cmcBlock; canister_id = Principal.fromActor(this) })) {
                                case (#Ok(cyclesReceived)) {
                                    sale := { sale with cyclesOwed = cyclesReceived };
                                    putCyclesSale(sale);
                                    null;
                                };
                                case (#Err(#Refunded({ block_index = ?_ }))) {
                                    sale := { sale with cmcRefunded = true };
                                    putCyclesSale(sale);
                                    ?"The CMC refunded the top-up: close the sale with closeCyclesSaleAdmin";
                                };
                                // No refund block: no ICP came back, so the sale can't be closed from the subaccount
                                case (#Err(#Refunded(refund))) {
                                    ?("The CMC refunded the top-up without a refund block: check it by hand: " # debug_show (refund));
                                };
                                case (#Err(error)) { ?("CMC notify_top_up failed: " # debug_show(error)) };
                            };
                        } catch (e) {
                            ?("CMC notify_top_up failed: " # Error.message(e));
                        };
                        switch (notifyError) {
                            case (?error) {
                                sale := { sale with lastError = ?error };
                                putCyclesSale(sale);
                                return #Ok(sale);
                            };
                            case (null) {};
                        };
                    };
                };
                case (_) {};
            };
            if (not sale.delivered) {
                switch (await* deliverCycles(sale.recipient, sale.cyclesOwed)) {
                    case (?error) {
                        sale := { sale with lastError = ?error };
                        putCyclesSale(sale);
                        return #Ok(sale);
                    };
                    case (null) {
                        sale := { sale with delivered = true };
                        putCyclesSale(sale);
                        cyclesTopupStats := {
                            topUps = cyclesTopupStats.topUps + 1;
                            icpPaidE8s = cyclesTopupStats.icpPaidE8s + sale.amountE8s;
                            cyclesSold = cyclesTopupStats.cyclesSold + sale.cyclesOwed;
                        };
                    };
                };
            };
            // The treasury and the team are paid independently: one failing doesn't hold up the other
            var disburseErrors : [Text] = [];
            if (not sale.treasuryPaid) {
                switch (await* payTreasuryFromCyclesSales(sale.cutE8s)) {
                    case (?error) { disburseErrors := Array.append(disburseErrors, [error]) };
                    case (null) {
                        sale := { sale with treasuryPaid = true };
                        putCyclesSale(sale);
                    };
                };
            };
            if (not sale.teamPaid) {
                switch (await* payTeamFromCyclesSales(sale.restE8s, sale.paymentTransactionBlockId)) {
                    case (?error) { disburseErrors := Array.append(disburseErrors, [error]) };
                    case (null) {
                        sale := { sale with teamPaid = true };
                        putCyclesSale(sale);
                    };
                };
            };
            if (disburseErrors.size() > 0) {
                sale := { sale with lastError = ?Text.join("; ", disburseErrors.vals()) };
                putCyclesSale(sale);
                return #Ok(sale);
            };
            removeCyclesSale(paymentTransactionBlockId);
            return #Ok(sale);
        } catch (e) {
            let error = "Processing the cycles sale failed: " # Error.message(e);
            switch (getCyclesSale(paymentTransactionBlockId)) {
                case (?open) { putCyclesSale({ open with lastError = ?error }) };
                case (null) {};
            };
            return #Err(#Other(error));
        } finally {
            switch (getCyclesSale(paymentTransactionBlockId)) {
                case (?open) { putCyclesSale({ open with inFlight = false }) };
                case (null) {};
            };
        };
    };

    // One call: pulls amountE8s with icrc2_transfer_from, then delivers the cycles. The caller
    // first approves GameState for amountE8s plus the ICP ledger fee.
    public shared (msg) func buyCycles(buyInput : Types.BuyCyclesInput) : async Types.BuyCyclesResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        switch (checkBuyCycles(msg.caller, buyInput)) {
            case (?error) { return #Err(error); };
            case (null) {};
        };
        switch (await* probeCyclesRecipient(buyInput.recipient)) {
            case (?error) { return #Err(error); };
            case (null) {};
        };
        switch (await* refreshIcpXdrRate()) {
            case (?error) { return #Err(error); };
            case (null) {};
        };
        // An admin may have paused, disabled or changed the limits during the awaits
        switch (checkBuyCycles(msg.caller, buyInput)) {
            case (?error) { return #Err(error); };
            case (null) {};
        };
        // Fixed before the pull's await, so the amounts match the limits just checked
        let cutE8s = cyclesSaleCutE8s(buyInput.amountE8s);
        let restE8s = cyclesSaleRestE8s(buyInput.amountE8s);
        let cyclesAtRate = icpToCycles(restE8s, icpXdrRate.xdr_permyriad_per_icp);
        let memo = Blob.fromArray(Array.append<Nat8>([MEMO_BUY_CYCLES_MARKER], Blob.toArray(Principal.toBlob(cyclesRecipientOwner(buyInput.recipient)))));
        let transferResult = try {
            await ICP_LEDGER_ACTOR.icrc2_transfer_from({
                from = { owner = msg.caller; subaccount = buyInput.fromSubaccount };
                to = { owner = Principal.fromActor(this); subaccount = ?CYCLES_SALES_SUBACCOUNT };
                amount = buyInput.amountE8s;
                fee = null;
                memo = ?memo;
                created_at_time = null;
                spender_subaccount = null;
            });
        } catch (e) {
            return #Err(#Other("Payment failed: " # Error.message(e)));
        };
        let paymentTransactionBlockId = switch (transferResult) {
            case (#Err(error)) { return #Err(#Other("Payment failed: " # debug_show(error))); };
            case (#Ok(blockIndex)) { Nat64.fromNat(blockIndex) };
        };
        // From here on the record holds the payment, before any other await
        let source : Types.CyclesSaleSource = if (Cycles.balance() >= PROTOCOL_CYCLES_BALANCE_BUFFER + cyclesAtRate) { #OwnCycles } else { #Cmc };
        let now = Nat64.fromNat(Int.abs(Time.now()));
        putCyclesSale({
            paymentTransactionBlockId;
            caller = msg.caller;
            fromSubaccount = buyInput.fromSubaccount;
            recipient = buyInput.recipient;
            amountE8s = buyInput.amountE8s;
            cutE8s;
            restE8s;
            source;
            cmcBlock = null;
            cmcRefunded = false;
            cyclesOwed = if (source == #OwnCycles) { cyclesAtRate } else { 0 };
            delivered = false;
            treasuryPaid = cutE8s == 0;
            teamPaid = source == #Cmc;
            inFlight = false;
            lastError = null;
            createdAt = now;
            updatedAt = now;
        });
        func notDelivered(detail : Text) : Types.BuyCyclesResult {
            #Err(#Other("Payment received in block " # Nat64.toText(paymentTransactionBlockId) # ", but the cycles were not delivered yet. It is recorded for a retry by an admin: " # detail));
        };
        switch (await* processCyclesSale(paymentTransactionBlockId)) {
            case (#Ok(sale)) {
                if (sale.delivered) {
                    return #Ok({ cyclesAdded = sale.cyclesOwed; paymentTransactionBlockId });
                };
                return notDelivered(switch (sale.lastError) { case (?text) { text }; case (null) { "" } });
            };
            case (#Err(error)) {
                return notDelivered(switch (error) { case (#Other(text)) { text }; case (_) { debug_show (error) } });
            };
        };
    };

    public query func quoteCycles(amountE8s : Nat) : async Types.CyclesQuoteResult {
        if (icpXdrRate.xdr_permyriad_per_icp == 0) {
            return #Err(#Other("No ICP/XDR rate yet"));
        };
        return #Ok({
            estimatedCycles = icpToCycles(cyclesSaleRestE8s(amountE8s), icpXdrRate.xdr_permyriad_per_icp);
            feePercent = protocolOperationFeesCut;
            xdrPermyriadPerIcp = icpXdrRate.xdr_permyriad_per_icp;
            rateTimestampSeconds = icpXdrRate.timestamp_seconds;
            minE8s = MIN_CYCLES_TOPUP_E8S;
            maxE8s = maxCyclesTopupE8s();
            access = CYCLES_RECIPIENT_ACCESS;
            paused = PAUSE_PROTOCOL or PAUSE_CYCLES_TOPUP;
        });
    };

    // Delivered sales only
    public query func getCyclesTopupStats() : async Types.Result<Types.CyclesTopupStats, Types.ApiError> {
        return #Ok(cyclesTopupStats);
    };

    public shared (msg) func refreshIcpXdrRateAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        switch (await* refreshIcpXdrRate()) {
            case (?error) { return #Err(error); };
            case (null) { return #Ok({ auth = "ICP/XDR rate: " # debug_show(icpXdrRate) }); };
        };
    };

    // Sales that are not fully settled
    public query (msg) func getCyclesSalesAdmin() : async Types.CyclesSalesResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(Iter.toArray(Iter.map<(Text, Types.CyclesSale), Types.CyclesSale>(Trie.iter(cyclesSales), func((_, sale)) { sale })));
    };

    public query (msg) func getClosedCyclesSalesAdmin() : async Types.ClosedCyclesSalesResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(Iter.toArray(Iter.map<(Text, Types.ClosedCyclesSale), Types.ClosedCyclesSale>(Trie.iter(closedCyclesSales), func((_, closed)) { closed })));
    };

    public shared (msg) func retryCyclesSaleAdmin(paymentTransactionBlockId : Nat64) : async Types.Result<Types.CyclesSale, Types.ApiError> {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return await* processCyclesSale(paymentTransactionBlockId);
    };

    // The way out for a sale that can't be delivered, e.g. a recipient deleted after the probe:
    // sends the sale's ICP minus the ledger fees to the team wallet, regardless of DISBURSE_FUNDS_TO_TEAM,
    // and moves the sale to closedCyclesSales. The team refunds the payer by hand from that record.
    // Only while the sale's ICP is in the cycles-sales subaccount: before any transfer out, or
    // after the CMC refunded it (then minus the fees of the CMC transfer and of its refund too).
    public shared (msg) func closeCyclesSaleAdmin(paymentTransactionBlockId : Nat64) : async Types.ClosedCyclesSaleResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let sale = switch (getCyclesSale(paymentTransactionBlockId)) {
            case (null) { return #Err(#InvalidId); };
            case (?existing) { existing };
        };
        let disbursed = (sale.cutE8s > 0 and sale.treasuryPaid) or (sale.source == #OwnCycles and sale.teamPaid);
        if (sale.inFlight or sale.delivered or (sale.cmcBlock != null and not sale.cmcRefunded) or disbursed) {
            return #Err(#Other("Cycles sale " # Nat64.toText(paymentTransactionBlockId) # " can't be closed: it is being processed, it was delivered, or part of its ICP has left the cycles-sales subaccount"));
        };
        let feesE8s = if (sale.cmcRefunded) { 3 * ICP_LEDGER_FEE_E8S } else { ICP_LEDGER_FEE_E8S };
        let sweepE8s : Nat = sale.amountE8s - Nat.min(sale.amountE8s, feesE8s);
        putCyclesSale({ sale with inFlight = true });
        try {
            switch (await* transferToTeamFromCyclesSales(sweepE8s, paymentTransactionBlockId)) {
                case (#Err(error)) {
                    D.print("GameState: closeCyclesSaleAdmin - closing cycles sale " # Nat64.toText(paymentTransactionBlockId) # " failed: " # error);
                    return #Err(#Other("Closing failed: " # error));
                };
                case (#Ok(teamBlockIndex)) {
                    let now = Nat64.fromNat(Int.abs(Time.now()));
                    let closed : Types.ClosedCyclesSale = { sale = { sale with inFlight = false; updatedAt = now }; sweptE8s = sweepE8s; teamBlockIndex; closedAt = now };
                    closedCyclesSales := Trie.put(closedCyclesSales, cyclesTrieKey(Nat64.toText(paymentTransactionBlockId)), Text.equal, closed).0;
                    removeCyclesSale(paymentTransactionBlockId);
                    D.print("GameState: closeCyclesSaleAdmin - closed cycles sale " # Nat64.toText(paymentTransactionBlockId) # ", " # Nat.toText(sweepE8s) # " e8s to the team in block " # Nat64.toText(teamBlockIndex));
                    return #Ok(closed);
                };
            };
        } catch (e) {
            return #Err(#Other("Closing failed: " # Error.message(e)));
        } finally {
            switch (getCyclesSale(paymentTransactionBlockId)) {
                case (?open) { putCyclesSale({ open with inFlight = false }) };
                case (null) {};
            };
        };
    };

    // The ICP of unsettled sales, plus the ledger fees still to pay
    public shared (msg) func getCyclesSalesBalanceAdmin() : async Types.Result<Nat, Types.ApiError> {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        try {
            return #Ok(await ICP_LEDGER_ACTOR.icrc1_balance_of({ owner = Principal.fromActor(this); subaccount = ?CYCLES_SALES_SUBACCOUNT }));
        } catch (e) {
            return #Err(#Other(Error.message(e)));
        };
    };

    public shared (msg) func addCyclesRecipientAdmin(recipientInput : Types.CyclesRecipientInput) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        switch (checkCyclesRecipientAllowed(recipientInput.recipient)) {
            case (?error) { return #Err(error); };
            case (null) {};
        };
        let key = cyclesRecipientKey(recipientInput.recipient);
        switch (getCyclesRecipientEntry(key)) {
            case (?existing) {
                putCyclesRecipientEntry(key, { existing with recipient = recipientInput.recipient; name = recipientInput.name });
                return #Ok({ auth = "You renamed cycles recipient " # key # " (enabled: " # debug_show(existing.enabled) # ")" });
            };
            case (null) {
                putCyclesRecipientEntry(key, {
                    recipient = recipientInput.recipient;
                    name = recipientInput.name;
                    enabled = true;
                    addedAt = Nat64.fromNat(Int.abs(Time.now()));
                });
                return #Ok({ auth = "You added cycles recipient " # key });
            };
        };
    };

    public shared (msg) func removeCyclesRecipientAdmin(recipient : Types.CyclesRecipient) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let key = cyclesRecipientKey(recipient);
        let (remaining, removed) = Trie.remove(cyclesRecipients, cyclesTrieKey(key), Text.equal);
        switch (removed) {
            case (null) { return #Err(#InvalidId); };
            case (?_) {
                cyclesRecipients := remaining;
                return #Ok({ auth = "You removed cycles recipient " # key });
            };
        };
    };

    // A disabled recipient is refused in #Open mode too
    public shared (msg) func setCyclesRecipientEnabledAdmin(enabledInput : Types.CyclesRecipientEnabledInput) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let key = cyclesRecipientKey(enabledInput.recipient);
        switch (getCyclesRecipientEntry(key)) {
            case (null) { return #Err(#InvalidId); };
            case (?entry) {
                putCyclesRecipientEntry(key, { entry with enabled = enabledInput.enabled });
                return #Ok({ auth = "You set cycles recipient " # key # " enabled to " # debug_show(enabledInput.enabled) });
            };
        };
    };

    public query (msg) func getCyclesRecipientsAdmin() : async Types.CyclesRecipientsResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok(Iter.toArray(Iter.map<(Text, Types.CyclesRecipientEntry), Types.CyclesRecipientEntry>(Trie.iter(cyclesRecipients), func((_, entry)) { entry })));
    };

    public shared (msg) func setCyclesRecipientAccessAdmin(access : Types.CyclesRecipientAccess) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        CYCLES_RECIPIENT_ACCESS := access;
        return #Ok({ auth = "You set the cycles recipient access to " # debug_show(access) });
    };

    public shared (msg) func togglePauseCyclesTopupAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        PAUSE_CYCLES_TOPUP := not PAUSE_CYCLES_TOPUP;
        return #Ok({ auth = "You set the cycles top-up pause flag to " # debug_show(PAUSE_CYCLES_TOPUP) });
    };

    public shared (msg) func setCyclesTopupLimitsAdmin(limits : Types.CyclesTopupLimitsInput) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (limits.minE8s < MIN_CYCLES_TOPUP_LIMIT_E8S or limits.minE8s > limits.maxE8s or limits.maxE8s > MAX_CYCLES_TOPUP_LIMIT_E8S) {
            return #Err(#Other("Need " # Nat.toText(MIN_CYCLES_TOPUP_LIMIT_E8S) # " <= minE8s <= maxE8s <= " # Nat.toText(MAX_CYCLES_TOPUP_LIMIT_E8S)));
        };
        MIN_CYCLES_TOPUP_E8S := limits.minE8s;
        MAX_CYCLES_TOPUP_E8S := limits.maxE8s;
        return #Ok({ auth = "You set the cycles top-up limits to " # debug_show(limits) });
    };

// Automatic top-ups of the protocol canisters from GameState's cycles balance
    // Only the cycles field is declared: the full canister_status_result no longer decodes now
    // that log_visibility has an allowed_viewers variant
    transient let IC0_STATUS : actor {
        canister_status : shared { canister_id : Principal } -> async { cycles : Nat };
    } = actor ("aaaaa-aa");

    transient let MAX_AUTO_TOPUP_CYCLES : Nat = 5 * Constants.CYCLES_TRILLION;
    transient let MAX_AUTO_TOPUP_THRESHOLD_CYCLES : Nat = 25 * Constants.CYCLES_TRILLION;
    transient let MAX_AUTO_TOPUP_TARGETS : Nat = 50;
    transient let MIN_AUTO_TOPUP_INTERVAL_SECONDS : Nat = 600;
    transient let AUTO_TOPUP_LOG_SIZE : Nat = 200;

    var autoTopupTargets : [Types.AutoTopupTarget] = [];
    var autoTopupIntervalSeconds : Nat = 6 * 60 * 60;
    var autoTopupLog : [Types.AutoTopupRecord] = [];
    var autoTopupLastRunAt : Nat64 = 0;
    transient let AUTO_TOPUP_STALE_RUN_NS : Nat = 60 * 60 * 1_000_000_000;
    transient var autoTopupRunning : Bool = false;
    transient var autoTopupRunId : Nat = 0;
    transient var autoTopupRunStartedNs : Nat = 0;
    transient var autoTopupTimerId : ?Timer.TimerId = null;

    // Cycles still to deliver to buyCycles buyers, from GameState's balance or minted at the CMC
    private func cyclesOwedToBuyers() : Nat {
        var owed = 0;
        for ((_, sale) in Trie.iter(cyclesSales)) {
            if (not sale.delivered) {
                owed += sale.cyclesOwed;
            };
        };
        owed;
    };

    private func stopAutoTopupTimer() {
        switch (autoTopupTimerId) {
            case (?id) { Timer.cancelTimer(id); autoTopupTimerId := null };
            case (null) {};
        };
    };

    private func startAutoTopupTimer<system>() {
        stopAutoTopupTimer();
        autoTopupTimerId := ?Timer.recurringTimer<system>(#seconds(autoTopupIntervalSeconds), autoTopupTick);
    };

    private func autoTopupTick() : async () {
        try {
            ignore await* runAutoTopup();
        } catch (e) {
            D.print("GameState: autoTopupTick - failed: " # Error.message(e));
        };
    };

    private func autoTopupOne(target : Types.AutoTopupTarget, runId : Nat) : async* Types.AutoTopupRecord {
        let record : Types.AutoTopupRecord = {
            canisterId = target.canisterId;
            name = target.name;
            checkedAt = Nat64.fromNat(Int.abs(Time.now()));
            balanceCycles = null;
            sentCycles = 0;
            error = null;
        };
        let balance = try {
            (await IC0_STATUS.canister_status({ canister_id = target.canisterId })).cycles;
        } catch (e) {
            return { record with error = ?("Reading the balance failed: " # Error.message(e)) };
        };
        if (balance >= target.thresholdCycles) {
            return { record with balanceCycles = ?balance };
        };
        if (autoTopupRunId != runId) {
            return { record with balanceCycles = ?balance; error = ?"A newer run took over" };
        };
        if (Cycles.balance() < PROTOCOL_CYCLES_BALANCE_BUFFER + cyclesOwedToBuyers() + target.topupCycles) {
            return { record with balanceCycles = ?balance; error = ?"GameState's balance is below its buffer plus the cycles owed to buyers plus the top-up" };
        };
        try {
            Cycles.add<system>(target.topupCycles);
            await IC0.deposit_cycles({ canister_id = target.canisterId });
            return { record with balanceCycles = ?balance; sentCycles = target.topupCycles };
        } catch (e) {
            return { record with balanceCycles = ?balance; error = ?("Depositing the cycles failed: " # Error.message(e)) };
        };
    };

    // Returns a record for every target; the log keeps only top-ups and errors.
    // A run that has waited an hour on a call that never returns no longer blocks the next run.
    private func runAutoTopup() : async* ?[Types.AutoTopupRecord] {
        if (autoTopupRunning and nowNs() < autoTopupRunStartedNs + AUTO_TOPUP_STALE_RUN_NS) {
            return null;
        };
        autoTopupRunId += 1;
        let runId = autoTopupRunId;
        autoTopupRunning := true;
        autoTopupRunStartedNs := nowNs();
        let records = Buffer.Buffer<Types.AutoTopupRecord>(autoTopupTargets.size());
        try {
            label targets for (target in autoTopupTargets.vals()) {
                if (autoTopupRunId != runId) {
                    break targets;
                };
                let record = await* autoTopupOne(target, runId);
                records.add(record);
                if (record.sentCycles > 0 or record.error != null) {
                    D.print("GameState: runAutoTopup - " # debug_show(record));
                    let log = Array.append<Types.AutoTopupRecord>([record], autoTopupLog);
                    autoTopupLog := Array.subArray<Types.AutoTopupRecord>(log, 0, Nat.min(log.size(), AUTO_TOPUP_LOG_SIZE));
                };
            };
            if (autoTopupRunId == runId) {
                autoTopupLastRunAt := Nat64.fromNat(Int.abs(Time.now()));
            };
        } catch (e) {
            D.print("GameState: runAutoTopup - failed: " # Error.message(e));
        } finally {
            if (autoTopupRunId == runId) {
                autoTopupRunning := false;
            };
        };
        return ?Buffer.toArray(records);
    };

    public shared (msg) func setAutoTopupTargetAdmin(target : Types.AutoTopupTarget) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (target.thresholdCycles == 0 or target.thresholdCycles > MAX_AUTO_TOPUP_THRESHOLD_CYCLES or target.topupCycles == 0 or target.topupCycles > MAX_AUTO_TOPUP_CYCLES) {
            return #Err(#Other("Need 0 < thresholdCycles <= " # Nat.toText(MAX_AUTO_TOPUP_THRESHOLD_CYCLES) # " and 0 < topupCycles <= " # Nat.toText(MAX_AUTO_TOPUP_CYCLES)));
        };
        // The protocol treats cycles sent straight to a mAIner as an unofficial top-up and burns most of them.
        // The ShareService is in the same registry, and is a valid target.
        switch (getMainerAgentCanister(Principal.toText(target.canisterId))) {
            case (?{ canisterType = #MainerAgent(#ShareService) }) {};
            case (?_) { return #Err(#Other("A mAIner can't be an auto top-up target")); };
            case (null) {};
        };
        let others = Array.filter<Types.AutoTopupTarget>(autoTopupTargets, func(t) { t.canisterId != target.canisterId });
        if (others.size() == autoTopupTargets.size() and autoTopupTargets.size() >= MAX_AUTO_TOPUP_TARGETS) {
            return #Err(#Other("There are already " # Nat.toText(MAX_AUTO_TOPUP_TARGETS) # " auto top-up targets"));
        };
        let action = if (others.size() == autoTopupTargets.size()) { "added" } else { "updated" };
        autoTopupTargets := Array.append<Types.AutoTopupTarget>(others, [target]);
        return #Ok({ auth = "You " # action # " auto top-up target " # Principal.toText(target.canisterId) });
    };

    public shared (msg) func removeAutoTopupTargetAdmin(canisterId : Principal) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        let others = Array.filter<Types.AutoTopupTarget>(autoTopupTargets, func(t) { t.canisterId != canisterId });
        if (others.size() == autoTopupTargets.size()) {
            return #Err(#InvalidId);
        };
        autoTopupTargets := others;
        return #Ok({ auth = "You removed auto top-up target " # Principal.toText(canisterId) });
    };

    // A running timer takes the new interval at once
    public shared (msg) func setAutoTopupIntervalAdmin(intervalSeconds : Nat) : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (intervalSeconds < MIN_AUTO_TOPUP_INTERVAL_SECONDS) {
            return #Err(#Other("Need intervalSeconds >= " # Nat.toText(MIN_AUTO_TOPUP_INTERVAL_SECONDS)));
        };
        autoTopupIntervalSeconds := intervalSeconds;
        if (autoTopupTimerId != null) {
            startAutoTopupTimer<system>();
        };
        return #Ok({ auth = "You set the auto top-up interval to " # Nat.toText(intervalSeconds) # " seconds" });
    };

    // The timer does not survive an upgrade: start it again after every GameState upgrade
    public shared (msg) func startAutoTopupTimerAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        startAutoTopupTimer<system>();
        return #Ok({ auth = "You started the auto top-up timer, every " # Nat.toText(autoTopupIntervalSeconds) # " seconds" });
    };

    public shared (msg) func stopAutoTopupTimerAdmin() : async Types.AuthRecordResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        stopAutoTopupTimer();
        return #Ok({ auth = "You stopped the auto top-up timer" });
    };

    public shared (msg) func runAutoTopupAdmin() : async Types.AutoTopupRunResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        try {
            switch (await* runAutoTopup()) {
                case (null) { return #Err(#Other("An auto top-up run is already in progress")); };
                case (?records) { return #Ok(records); };
            };
        } catch (e) {
            return #Err(#Other(Error.message(e)));
        };
    };

    public query (msg) func getAutoTopupAdmin() : async Types.AutoTopupStatusResult {
        if (Principal.isAnonymous(msg.caller)) {
            return #Err(#Unauthorized);
        };
        if (not Principal.isController(msg.caller)) {
            return #Err(#Unauthorized);
        };
        return #Ok({
            timerActive = autoTopupTimerId != null;
            intervalSeconds = autoTopupIntervalSeconds;
            running = autoTopupRunning;
            lastRunAt = autoTopupLastRunAt;
            targets = autoTopupTargets;
            log = autoTopupLog;
        });
    };

// Upgrade Hooks (TODO - Implementation: upgrade Motoko to use enhanced orthogonal persistence)
    system func preupgrade() {
        challengerCanistersStorageStable := Iter.toArray(challengerCanistersStorage.entries());
        judgeCanistersStorageStable := Iter.toArray(judgeCanistersStorage.entries());
        mainerCreatorCanistersStorageStable := Iter.toArray(mainerCreatorCanistersStorage.entries());
        mainerAgentCanistersStorageStable := Iter.toArray(mainerAgentCanistersStorage.entries());
        userToMainerAgentsStorageStable := Iter.toArray(userToMainerAgentsStorage.entries());
        openChallengeTopicsStorageStable := Iter.toArray(openChallengeTopicsStorage.entries());
        openChallengesStorageStable := Iter.toArray(openChallengesStorage.entries());
        mainerPromptsStable := Iter.toArray(mainerPrompts.entries());
        judgePromptsStable := Iter.toArray(judgePrompts.entries());
        submissionsStorageStable := Iter.toArray(submissionsStorage.entries());
        openSubmissionsQueueStable := Buffer.toArray(openSubmissionsQueue);
        scoredResponsesPerChallengeStable := Iter.toArray(scoredResponsesPerChallenge.entries());
        winnerDeclarationForChallengeStable := Iter.toArray(winnerDeclarationForChallenge.entries());
        sharedServiceCanistersStorageStable := Iter.toArray(sharedServiceCanistersStorage.entries());
        redeemedTransactionBlocksStorageStable := Iter.toArray(redeemedTransactionBlocksStorage.entries());
        redeemedFunnaiTransactionBlocksStorageStable := Iter.toArray(redeemedFunnaiTransactionBlocksStorage.entries());
        adminRoleAssignmentsStable := Iter.toArray(adminRoleAssignmentsStorage.entries());
        marketplaceListedMainerAgentsStorageStable := Iter.toArray(marketplaceListedMainerAgentsStorage.entries());
        userToMarketplaceListedMainersStorageStable := Iter.toArray(userToMarketplaceListedMainersStorage.entries());
        marketplaceReservedMainerAgentsStorageStable := Iter.toArray(marketplaceReservedMainerAgentsStorage.entries());
        userToMarketplaceReservedMainerStorageStable := Iter.toArray(userToMarketplaceReservedMainerStorage.entries());
        marketplaceSalesHistoryStable := Buffer.toArray(marketplaceSalesHistory);
        marketplaceMainerTransferFailuresStorageStable := Iter.toArray(marketplaceMainerTransferFailuresStorage.entries());
        unpaidRewardsStable := Iter.toArray(unpaidRewards.entries());
    };

    system func postupgrade() {
        challengerCanistersStorage := HashMap.fromIter(Iter.fromArray(challengerCanistersStorageStable), challengerCanistersStorageStable.size(), Text.equal, Text.hash);
        challengerCanistersStorageStable := [];
        judgeCanistersStorage := HashMap.fromIter(Iter.fromArray(judgeCanistersStorageStable), judgeCanistersStorageStable.size(), Text.equal, Text.hash);
        judgeCanistersStorageStable := [];
        mainerCreatorCanistersStorage := HashMap.fromIter(Iter.fromArray(mainerCreatorCanistersStorageStable), mainerCreatorCanistersStorageStable.size(), Text.equal, Text.hash);
        mainerCreatorCanistersStorageStable := [];
        mainerAgentCanistersStorage := HashMap.fromIter(Iter.fromArray(mainerAgentCanistersStorageStable), mainerAgentCanistersStorageStable.size(), Text.equal, Text.hash);
        mainerAgentCanistersStorageStable := [];
        userToMainerAgentsStorage := HashMap.fromIter(Iter.fromArray(userToMainerAgentsStorageStable), userToMainerAgentsStorageStable.size(), Principal.equal, Principal.hash);
        userToMainerAgentsStorageStable := [];
        openChallengeTopicsStorage := HashMap.fromIter(Iter.fromArray(openChallengeTopicsStorageStable), openChallengeTopicsStorageStable.size(), Text.equal, Text.hash);
        openChallengeTopicsStorageStable := [];
        openChallengesStorage := HashMap.fromIter(Iter.fromArray(openChallengesStorageStable), openChallengesStorageStable.size(), Text.equal, Text.hash);
        openChallengesStorageStable := [];
        mainerPrompts := HashMap.fromIter(Iter.fromArray(mainerPromptsStable), mainerPromptsStable.size(), Text.equal, Text.hash);
        mainerPromptsStable := [];
        judgePrompts := HashMap.fromIter(Iter.fromArray(judgePromptsStable), judgePromptsStable.size(), Text.equal, Text.hash);
        judgePromptsStable := [];
        submissionsStorage := HashMap.fromIter(Iter.fromArray(submissionsStorageStable), submissionsStorageStable.size(), Text.equal, Text.hash);
        submissionsStorageStable := [];
        openSubmissionsQueue := Buffer.fromArray(openSubmissionsQueueStable);
        openSubmissionsQueueStable := [];
        scoredResponsesPerChallenge := HashMap.fromIter(Iter.fromArray(scoredResponsesPerChallengeStable), scoredResponsesPerChallengeStable.size(), Text.equal, Text.hash);
        scoredResponsesPerChallengeStable := [];
        winnerDeclarationForChallenge := HashMap.fromIter(Iter.fromArray(winnerDeclarationForChallengeStable), winnerDeclarationForChallengeStable.size(), Text.equal, Text.hash);
        winnerDeclarationForChallengeStable := [];
        sharedServiceCanistersStorage := HashMap.fromIter(Iter.fromArray(sharedServiceCanistersStorageStable), sharedServiceCanistersStorageStable.size(), Text.equal, Text.hash);
        sharedServiceCanistersStorageStable := [];
        redeemedTransactionBlocksStorage := HashMap.fromIter(Iter.fromArray(redeemedTransactionBlocksStorageStable), redeemedTransactionBlocksStorageStable.size(), Nat.equal, Hash.hash);
        redeemedTransactionBlocksStorageStable := [];
        redeemedFunnaiTransactionBlocksStorage := HashMap.fromIter(Iter.fromArray(redeemedFunnaiTransactionBlocksStorageStable), redeemedFunnaiTransactionBlocksStorageStable.size(), Nat.equal, Hash.hash);
        redeemedFunnaiTransactionBlocksStorageStable := [];
        adminRoleAssignmentsStorage := HashMap.fromIter(Iter.fromArray(adminRoleAssignmentsStable), adminRoleAssignmentsStable.size(), Text.equal, Text.hash);
        adminRoleAssignmentsStable := [];
        marketplaceListedMainerAgentsStorage := HashMap.fromIter(Iter.fromArray(marketplaceListedMainerAgentsStorageStable), marketplaceListedMainerAgentsStorageStable.size(), Text.equal, Text.hash);
        marketplaceListedMainerAgentsStorageStable := [];
        userToMarketplaceListedMainersStorage := HashMap.fromIter(Iter.fromArray(userToMarketplaceListedMainersStorageStable), userToMarketplaceListedMainersStorageStable.size(), Principal.equal, Principal.hash);
        userToMarketplaceListedMainersStorageStable := [];
        marketplaceReservedMainerAgentsStorage := HashMap.fromIter(Iter.fromArray(marketplaceReservedMainerAgentsStorageStable), marketplaceReservedMainerAgentsStorageStable.size(), Text.equal, Text.hash);
        marketplaceReservedMainerAgentsStorageStable := [];
        userToMarketplaceReservedMainerStorage := HashMap.fromIter(Iter.fromArray(userToMarketplaceReservedMainerStorageStable), userToMarketplaceReservedMainerStorageStable.size(), Principal.equal, Principal.hash);
        userToMarketplaceReservedMainerStorageStable := [];
        marketplaceSalesHistory := Buffer.fromArray(marketplaceSalesHistoryStable);
        marketplaceSalesHistoryStable := [];
        marketplaceMainerTransferFailuresStorage := HashMap.fromIter(Iter.fromArray(marketplaceMainerTransferFailuresStorageStable), marketplaceMainerTransferFailuresStorageStable.size(), Nat.equal, Hash.hash);
        marketplaceMainerTransferFailuresStorageStable := [];
        unpaidRewards := HashMap.fromIter(Iter.fromArray(unpaidRewardsStable), unpaidRewardsStable.size(), Nat.equal, Hash.hash);
        unpaidRewardsStable := [];
    };
};
