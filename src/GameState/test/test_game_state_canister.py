"""Test game_state_canister endpoints

First deploy the canister:
$ dfx start --clean --background
$ dfx deploy --network local

Then run all the tests:
$ pytest -vv --exitfirst --network local test/test_game_state_canister.py

Or run a specific test:
$ pytest -vv --network local test/test_game_state_canister.py::test__health

To run it against a deployment to a network on mainnet, just replace `local` with the network in the commands above.
Example:
$ pytest -vv --network testing test/test_game_state_canister.py::test__health

This test file covers canister endpoints in the GameState canister.
Tests are organized to verify:
1. Anonymous callers are rejected for admin endpoints
2. Controller callers succeed for admin endpoints
3. Query endpoints work correctly
"""

import re
import subprocess
from pathlib import Path
import pytest
from icpp.smoketest import call_canister_api

# Test configuration
TEST_TYPE = "single_canister"  # vs "full_deployment" for integration tests

# Path to dfx.json relative to this test file
DFX_JSON_PATH = Path(__file__).parent / "../dfx.json"
CANISTER_NAME = "game_state_canister"


# =============================================================================
# Health & Basic Endpoints (no auth required)
# =============================================================================


def test__health(network: str) -> None:
    """Test health endpoint - should return Ok for any caller."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="health",
        canister_argument="()",
        network=network,
    )
    expected_response = '(variant { Ok = record { status_code = 200 : nat16;} })'
    assert response == expected_response


def test__getCanisterPrincipal(network: str) -> None:
    """Test getCanisterPrincipal endpoint."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getCanisterPrincipal",
        canister_argument="()",
        network=network,
    )
    # Response should be a principal text
    assert response.startswith('("')
    assert response.endswith('")')


# =============================================================================
# Protocol Pause Flag Endpoints
# =============================================================================


def test__togglePauseProtocolFlagAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test togglePauseProtocolFlagAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="togglePauseProtocolFlagAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skip(reason="Skipping to avoid state changes during smoke tests")
def test__togglePauseProtocolFlagAdmin_as_controller(network: str) -> None:
    """Test togglePauseProtocolFlagAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="togglePauseProtocolFlagAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok" in response


def test__getPauseProtocolFlag(network: str) -> None:
    """Test getPauseProtocolFlag - should return flag status."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getPauseProtocolFlag",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok = record { flag =" in response


# =============================================================================
# Cycles Transactions Admin Endpoints
# =============================================================================


def test__getCyclesTransactionsAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getCyclesTransactionsAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getCyclesTransactionsAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getCyclesTransactionsAdmin_as_controller(network: str) -> None:
    """Test getCyclesTransactionsAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getCyclesTransactionsAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


# =============================================================================
# Add Cycles Endpoint
# =============================================================================


def test__addCycles_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test addCycles - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="addCycles",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


# =============================================================================
# Whitelist Phase Endpoints
# =============================================================================


def test__toggleWhitelistPhaseActiveFlagAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test toggleWhitelistPhaseActiveFlagAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="toggleWhitelistPhaseActiveFlagAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getIsWhitelistPhaseActive(network: str) -> None:
    """Test getIsWhitelistPhaseActive - should return flag status."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getIsWhitelistPhaseActive",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok = record { flag =" in response


def test__togglePauseWhitelistMainerCreationFlagAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test togglePauseWhitelistMainerCreationFlagAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="togglePauseWhitelistMainerCreationFlagAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getPauseWhitelistMainerCreationFlag(network: str) -> None:
    """Test getPauseWhitelistMainerCreationFlag - should return flag status."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getPauseWhitelistMainerCreationFlag",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok = record { flag =" in response


# =============================================================================
# Mainer Creation Limit Endpoints
# =============================================================================


def test__setLimitForCreatingMainerAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setLimitForCreatingMainerAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setLimitForCreatingMainerAdmin",
        canister_argument='(record { mainerType = variant { ShareAgent }; newLimit = 100 : nat })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getLimitForCreatingMainerAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getLimitForCreatingMainerAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getLimitForCreatingMainerAdmin",
        canister_argument='(record { mainerType = variant { ShareAgent } })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getLimitForCreatingMainerAdmin_as_controller(network: str) -> None:
    """Test getLimitForCreatingMainerAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getLimitForCreatingMainerAdmin",
        canister_argument='(record { mainerType = variant { ShareAgent } })',
        network=network,
    )
    assert "variant { Ok =" in response


def test__getBonusCyclesTopupInPercent(network: str) -> None:
    """Test getBonusCyclesTopupInPercent - returns the effective percent for any caller.

    Locally the canister's cycles balance is far below PROTOCOL_CYCLES_BALANCE_BUFFER, so
    effectiveBonusCyclesTopupInPercent() gates the bonus off and returns 0.
    """
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getBonusCyclesTopupInPercent",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Ok = 0 : nat })"
    assert response == expected_response


def test__setBonusCyclesTopupInPercent_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setBonusCyclesTopupInPercent - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setBonusCyclesTopupInPercent",
        canister_argument="(50 : nat)",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__setBufferMainerCreation_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setBufferMainerCreation - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setBufferMainerCreation",
        canister_argument="(10 : nat)",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getBufferMainerCreation_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getBufferMainerCreation - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getBufferMainerCreation",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getBufferMainerCreation_as_controller(network: str) -> None:
    """Test getBufferMainerCreation - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getBufferMainerCreation",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__shouldCreatingMainersBeStopped(network: str) -> None:
    """Test shouldCreatingMainersBeStopped - public query."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="shouldCreatingMainersBeStopped",
        canister_argument='(record { mainerType = variant { ShareAgent } })',
        network=network,
    )
    assert "variant { Ok = record { flag =" in response


# =============================================================================
# Treasury Endpoints
# =============================================================================


def test__setTreasuryCanisterId_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setTreasuryCanisterId - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setTreasuryCanisterId",
        canister_argument='("aaaaa-aa")',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getTreasuryCanisterId_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getTreasuryCanisterId - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getTreasuryCanisterId",
        canister_argument="()",
        network=network,
    )
    # Returns error as text string for anonymous caller
    assert response == '("#Err(#Unauthorized)")'


def test__getTreasuryCanisterId_as_controller(network: str) -> None:
    """Test getTreasuryCanisterId - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getTreasuryCanisterId",
        canister_argument="()",
        network=network,
    )
    assert response.startswith('("')


def test__toggleDisburseFundsToTreasuryFlagAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test toggleDisburseFundsToTreasuryFlagAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="toggleDisburseFundsToTreasuryFlagAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getDisburseFundsToTreasuryFlag_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getDisburseFundsToTreasuryFlag - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getDisburseFundsToTreasuryFlag",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getDisburseFundsToTreasuryFlag_as_controller(network: str) -> None:
    """Test getDisburseFundsToTreasuryFlag - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getDisburseFundsToTreasuryFlag",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok = record { flag =" in response


def test__setMinimumIcpBalance_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setMinimumIcpBalance - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setMinimumIcpBalance",
        canister_argument="(1000000000 : nat)",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getMinimumIcpBalance_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getMinimumIcpBalance - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getMinimumIcpBalance",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getMinimumIcpBalance_as_controller(network: str) -> None:
    """Test getMinimumIcpBalance - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getMinimumIcpBalance",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


# =============================================================================
# GameState Thresholds Endpoints
# =============================================================================


def test__getGameStateThresholdsAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getGameStateThresholdsAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getGameStateThresholdsAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getGameStateThresholdsAdmin_as_controller(network: str) -> None:
    """Test getGameStateThresholdsAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getGameStateThresholdsAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


# =============================================================================
# Cycles Burn Rate Endpoints
# =============================================================================


def test__getCyclesBurnRate_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getCyclesBurnRate - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getCyclesBurnRate",
        canister_argument="(variant { Low })",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getCyclesBurnRate_as_controller(network: str) -> None:
    """Test getCyclesBurnRate - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getCyclesBurnRate",
        canister_argument="(variant { Low })",
        network=network,
    )
    assert "variant { Ok =" in response


# =============================================================================
# Subnets Admin Endpoints
# =============================================================================


def test__getSubnetsAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getSubnetsAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getSubnetsAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getSubnetsAdmin_as_controller(network: str) -> None:
    """Test getSubnetsAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getSubnetsAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


# =============================================================================
# Price Endpoints (Public)
# =============================================================================


def test__getPriceForShareAgent(network: str) -> None:
    """Test getPriceForShareAgent - public query."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getPriceForShareAgent",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getWhitelistPriceForShareAgent(network: str) -> None:
    """Test getWhitelistPriceForShareAgent - public query."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getWhitelistPriceForShareAgent",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getPriceForOwnMainer(network: str) -> None:
    """Test getPriceForOwnMainer - public query."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getPriceForOwnMainer",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getWhitelistPriceForOwnMainer(network: str) -> None:
    """Test getWhitelistPriceForOwnMainer - public query."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getWhitelistPriceForOwnMainer",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


# =============================================================================
# Auction Endpoints
# =============================================================================


def test__getIsMainerAuctionActive(network: str) -> None:
    """Test getIsMainerAuctionActive - public query."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getIsMainerAuctionActive",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok = record { flag =" in response


def test__getMainerAuctionTimerInfo(network: str) -> None:
    """Test getMainerAuctionTimerInfo - public query."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getMainerAuctionTimerInfo",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getNextMainerAuctionPriceDropAtNs(network: str) -> None:
    """Test getNextMainerAuctionPriceDropAtNs - public query."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNextMainerAuctionPriceDropAtNs",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getAvailableMainers(network: str) -> None:
    """Test getAvailableMainers - public query."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getAvailableMainers",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


# =============================================================================
# FUNNAI Cycles Endpoints
# =============================================================================


def test__getFunnaiCyclesPrice(network: str) -> None:
    """Test getFunnaiCyclesPrice - public query."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getFunnaiCyclesPrice",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getFunnaiCyclesPriceAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getFunnaiCyclesPriceAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getFunnaiCyclesPriceAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getFunnaiCyclesPriceAdmin_as_controller(network: str) -> None:
    """Test getFunnaiCyclesPriceAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getFunnaiCyclesPriceAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getMaxFunnaiTopupCyclesAmount(network: str) -> None:
    """Test getMaxFunnaiTopupCyclesAmount - public query."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getMaxFunnaiTopupCyclesAmount",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getMaxFunnaiTopupCyclesAmountAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getMaxFunnaiTopupCyclesAmountAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getMaxFunnaiTopupCyclesAmountAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getMaxFunnaiTopupCyclesAmountAdmin_as_controller(network: str) -> None:
    """Test getMaxFunnaiTopupCyclesAmountAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getMaxFunnaiTopupCyclesAmountAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


# =============================================================================
# Admin Roles Endpoints
# =============================================================================


def test__getAdminRoles_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getAdminRoles - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getAdminRoles",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getAdminRoles_as_controller(network: str) -> None:
    """Test getAdminRoles - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getAdminRoles",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


# =============================================================================
# Round Robin Index Endpoints
# =============================================================================


def test__getRoundRobinTopicIndexAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getRoundRobinTopicIndexAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getRoundRobinTopicIndexAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getRoundRobinTopicIndexAdmin_as_controller(network: str) -> None:
    """Test getRoundRobinTopicIndexAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getRoundRobinTopicIndexAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getRoundRobinChallengeIndexAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getRoundRobinChallengeIndexAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getRoundRobinChallengeIndexAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getRoundRobinChallengeIndexAdmin_as_controller(network: str) -> None:
    """Test getRoundRobinChallengeIndexAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getRoundRobinChallengeIndexAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


# =============================================================================
# Challenges Admin Endpoints
# =============================================================================


def test__getClosedChallengesAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getClosedChallengesAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getClosedChallengesAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getClosedChallengesAdmin_as_controller(network: str) -> None:
    """Test getClosedChallengesAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getClosedChallengesAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getNumClosedChallengesAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getNumClosedChallengesAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNumClosedChallengesAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getNumClosedChallengesAdmin_as_controller(network: str) -> None:
    """Test getNumClosedChallengesAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNumClosedChallengesAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getArchivedChallengesAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getArchivedChallengesAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getArchivedChallengesAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getArchivedChallengesAdmin_as_controller(network: str) -> None:
    """Test getArchivedChallengesAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getArchivedChallengesAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getNumArchivedChallengesAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getNumArchivedChallengesAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNumArchivedChallengesAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getNumArchivedChallengesAdmin_as_controller(network: str) -> None:
    """Test getNumArchivedChallengesAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNumArchivedChallengesAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getIsMigratingChallengesFlagAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getIsMigratingChallengesFlagAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getIsMigratingChallengesFlagAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getIsMigratingChallengesFlagAdmin_as_controller(network: str) -> None:
    """Test getIsMigratingChallengesFlagAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getIsMigratingChallengesFlagAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok = record { flag =" in response


# =============================================================================
# Current Challenges Endpoints
# =============================================================================


def test__getCurrentChallenges_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getCurrentChallenges - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getCurrentChallenges",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getCurrentChallengesAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getCurrentChallengesAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getCurrentChallengesAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getCurrentChallengesAdmin_as_controller(network: str) -> None:
    """Test getCurrentChallengesAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getCurrentChallengesAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getNumCurrentChallengesAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getNumCurrentChallengesAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNumCurrentChallengesAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getNumCurrentChallengesAdmin_as_controller(network: str) -> None:
    """Test getNumCurrentChallengesAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNumCurrentChallengesAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


# =============================================================================
# Submissions Admin Endpoints
# =============================================================================


def test__getOpenSubmissionsAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getOpenSubmissionsAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getOpenSubmissionsAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getOpenSubmissionsAdmin_as_controller(network: str) -> None:
    """Test getOpenSubmissionsAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getOpenSubmissionsAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getNumOpenSubmissionsAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getNumOpenSubmissionsAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNumOpenSubmissionsAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getNumOpenSubmissionsAdmin_as_controller(network: str) -> None:
    """Test getNumOpenSubmissionsAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNumOpenSubmissionsAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getOpenSubmissionsQueueSizeAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getOpenSubmissionsQueueSizeAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getOpenSubmissionsQueueSizeAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getOpenSubmissionsQueueSizeAdmin_as_controller(network: str) -> None:
    """Test getOpenSubmissionsQueueSizeAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getOpenSubmissionsQueueSizeAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getSubmissionsAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getSubmissionsAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getSubmissionsAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getSubmissionsAdmin_as_controller(network: str) -> None:
    """Test getSubmissionsAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getSubmissionsAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getNumSubmissionsAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getNumSubmissionsAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNumSubmissionsAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getNumSubmissionsAdmin_as_controller(network: str) -> None:
    """Test getNumSubmissionsAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNumSubmissionsAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getNumArchivedSubmissionsAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getNumArchivedSubmissionsAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNumArchivedSubmissionsAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getNumArchivedSubmissionsAdmin_as_controller(network: str) -> None:
    """Test getNumArchivedSubmissionsAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNumArchivedSubmissionsAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getNumSubmissionsToMigrateAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getNumSubmissionsToMigrateAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNumSubmissionsToMigrateAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getNumSubmissionsToMigrateAdmin_as_controller(network: str) -> None:
    """Test getNumSubmissionsToMigrateAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNumSubmissionsToMigrateAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


# =============================================================================
# Scored Challenges Admin Endpoints
# =============================================================================


def test__getScoredChallengesAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getScoredChallengesAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getScoredChallengesAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getScoredChallengesAdmin_as_controller(network: str) -> None:
    """Test getScoredChallengesAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getScoredChallengesAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getNumScoredChallengesAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getNumScoredChallengesAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNumScoredChallengesAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getNumScoredChallengesAdmin_as_controller(network: str) -> None:
    """Test getNumScoredChallengesAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNumScoredChallengesAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


# =============================================================================
# mAIner Agent Canister Endpoints
# =============================================================================


def test__getMainerAgentCanistersForUser_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getMainerAgentCanistersForUser - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getMainerAgentCanistersForUser",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getMainerAgentCanistersAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getMainerAgentCanistersAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getMainerAgentCanistersAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getMainerAgentCanistersAdmin_as_controller(network: str) -> None:
    """Test getMainerAgentCanistersAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getMainerAgentCanistersAdmin",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getMainerAgentCanisterInfo_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getMainerAgentCanisterInfo - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getMainerAgentCanisterInfo",
        canister_argument='(record { address = "aaaaa-aa" })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


# =============================================================================
# Protocol Activity & Winners (Public Queries)
# =============================================================================


def test__getRecentChallengeWinners_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getRecentChallengeWinners - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getRecentChallengeWinners",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getRecentProtocolActivity(network: str) -> None:
    """Test getRecentProtocolActivity - public query."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getRecentProtocolActivity",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getProtocolTotalCyclesBurnt(network: str) -> None:
    """Test getProtocolTotalCyclesBurnt - public query."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getProtocolTotalCyclesBurnt",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


# =============================================================================
# Official Canisters Admin Endpoint
# =============================================================================


def test__getOfficialCanistersAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getOfficialCanistersAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getOfficialCanistersAdmin",
        canister_argument="()",
        network=network,
    )
    # Returns empty vec for anonymous
    assert response == "(vec {})"


def test__getOfficialCanistersAdmin_as_controller(network: str) -> None:
    """Test getOfficialCanistersAdmin - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getOfficialCanistersAdmin",
        canister_argument="()",
        network=network,
    )
    assert response.startswith("(vec {")


# =============================================================================
# Protocol Cycles Balance Endpoints
# =============================================================================


def test__getProtocolCyclesBalanceBuffer_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getProtocolCyclesBalanceBuffer - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getProtocolCyclesBalanceBuffer",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getProtocolCyclesBalanceBuffer_as_controller(network: str) -> None:
    """Test getProtocolCyclesBalanceBuffer - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getProtocolCyclesBalanceBuffer",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


def test__getCyclesBalanceThresholdFunnaiTopups_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getCyclesBalanceThresholdFunnaiTopups - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getCyclesBalanceThresholdFunnaiTopups",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getCyclesBalanceThresholdFunnaiTopups_as_controller(network: str) -> None:
    """Test getCyclesBalanceThresholdFunnaiTopups - controller should succeed."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getCyclesBalanceThresholdFunnaiTopups",
        canister_argument="()",
        network=network,
    )
    assert "variant { Ok =" in response


# =============================================================================
# Mockup Endpoints (commented out in source code)
# =============================================================================
# NOTE: Mockup functions are commented out in Main.mo, so tests are disabled


# =============================================================================
# Admin Setter Endpoints
# =============================================================================


def test__setTokenLedgerCanisterId_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setTokenLedgerCanisterId - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setTokenLedgerCanisterId",
        canister_argument='("aaaaa-aa")',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__setArchiveCanisterId_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setArchiveCanisterId - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setArchiveCanisterId",
        canister_argument='("aaaaa-aa")',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__setApiCanisterId_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setApiCanisterId - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setApiCanisterId",
        canister_argument='("aaaaa-aa")',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__setGameStateThresholdsAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setGameStateThresholdsAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setGameStateThresholdsAdmin",
        canister_argument='(record { thresholdArchiveClosedChallenges = 150; thresholdMaxOpenChallenges = 4; thresholdMaxOpenSubmissions = 140; thresholdScoredResponsesPerChallenge = 27 })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__setCyclesBurnRateAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setCyclesBurnRateAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setCyclesBurnRateAdmin",
        canister_argument='(record { cyclesBurnRateDefault = variant { Low }; cyclesBurnRate = record { cycles = 1000000 : nat; timeInterval = variant { Daily } } })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__setSubnetsAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setSubnetsAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setSubnetsAdmin",
        canister_argument='(record { subnetShareAgentCtrl = "test"; subnetShareServiceCtrl = "test"; subnetShareServiceLlm = "test" })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__setIcpForShareAgentAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setIcpForShareAgentAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setIcpForShareAgentAdmin",
        canister_argument="(10 : nat64)",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__setIcpForWhitelistShareAgentAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setIcpForWhitelistShareAgentAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setIcpForWhitelistShareAgentAdmin",
        canister_argument="(5 : nat64)",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__setIcpForOwnMainerAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setIcpForOwnMainerAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setIcpForOwnMainerAdmin",
        canister_argument="(1000 : nat64)",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__setIcpForWhitelistOwnMainerAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setIcpForWhitelistOwnMainerAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setIcpForWhitelistOwnMainerAdmin",
        canister_argument="(500 : nat64)",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__setFunnaiCyclesPrice_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setFunnaiCyclesPrice - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setFunnaiCyclesPrice",
        canister_argument="(400000000000 : nat)",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__setMaxFunnaiTopupCyclesAmount_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setMaxFunnaiTopupCyclesAmount - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setMaxFunnaiTopupCyclesAmount",
        canister_argument="(1000000000000 : nat)",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__setProtocolCyclesBalanceBuffer_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setProtocolCyclesBalanceBuffer - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setProtocolCyclesBalanceBuffer",
        canister_argument="(400 : nat)",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__setCyclesBalanceThresholdFunnaiTopups_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setCyclesBalanceThresholdFunnaiTopups - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setCyclesBalanceThresholdFunnaiTopups",
        canister_argument="(100 : nat)",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__setNumSubmissionsToMigrateAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setNumSubmissionsToMigrateAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setNumSubmissionsToMigrateAdmin",
        canister_argument="(100 : nat)",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__setOfficialMainerAgentCanisterWasmHashAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setOfficialMainerAgentCanisterWasmHashAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setOfficialMainerAgentCanisterWasmHashAdmin",
        canister_argument='(record { wasmHash = blob "\\00\\01\\02\\03"; textNote = "test" })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__setRewardPerChallengeAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setRewardPerChallengeAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setRewardPerChallengeAdmin",
        canister_argument="(1000000 : nat)",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


# =============================================================================
# Admin Role Management Endpoints
# =============================================================================


def test__assignAdminRole_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test assignAdminRole - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="assignAdminRole",
        canister_argument='(record { "principal" = "aaaaa-aa"; role = variant { AdminQuery }; note = "test" })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__revokeAdminRole_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test revokeAdminRole - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="revokeAdminRole",
        canister_argument='("aaaaa-aa")',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


# =============================================================================
# Auction Management Endpoints
# =============================================================================


def test__setupAuctionAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setupAuctionAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setupAuctionAdmin",
        canister_argument="(vec { 100 : nat64; 90 : nat64; 80 : nat64 }, 60 : nat)",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__startAuctionAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test startAuctionAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="startAuctionAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__stopAuctionAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test stopAuctionAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="stopAuctionAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__setAuctionIntervalSecondsAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setAuctionIntervalSecondsAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setAuctionIntervalSecondsAdmin",
        canister_argument="(60 : nat)",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__setAuctionPricesAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setAuctionPricesAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setAuctionPricesAdmin",
        canister_argument="(vec { 100 : nat64; 90 : nat64; 80 : nat64 })",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


# =============================================================================
# Reset & Migration Endpoints
# =============================================================================


def test__resetIsMigratingChallengesFlagAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test resetIsMigratingChallengesFlagAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="resetIsMigratingChallengesFlagAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__resetRoundRobinTopicIndexAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test resetRoundRobinTopicIndexAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="resetRoundRobinTopicIndexAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__resetRoundRobinChallengeIndexAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test resetRoundRobinChallengeIndexAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="resetRoundRobinChallengeIndexAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__resetCurrentChallengesAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test resetCurrentChallengesAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="resetCurrentChallengesAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__resetCyclesFlowAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test resetCyclesFlowAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="resetCyclesFlowAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__migrateArchivedChallengesAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test migrateArchivedChallengesAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="migrateArchivedChallengesAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__migrateSubmissionsAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test migrateSubmissionsAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="migrateSubmissionsAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__migrateWinnerDeclarationsAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test migrateWinnerDeclarationsAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="migrateWinnerDeclarationsAdmin",
        canister_argument='(vec { "challenge1"; "challenge2" })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__migrateScoredResponsesForChallengeAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test migrateScoredResponsesForChallengeAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="migrateScoredResponsesForChallengeAdmin",
        canister_argument='("challenge1")',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


# =============================================================================
# Transaction Management Endpoints
# =============================================================================


def test__getRedeemedTransactionBlockAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getRedeemedTransactionBlockAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getRedeemedTransactionBlockAdmin",
        canister_argument="(record { paymentTransactionBlockId = 1 : nat64 })",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getRedeemedTransactionBlocksAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getRedeemedTransactionBlocksAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getRedeemedTransactionBlocksAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__removeRedeemedTransactionBlockAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test removeRedeemedTransactionBlockAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="removeRedeemedTransactionBlockAdmin",
        canister_argument="(record { paymentTransactionBlockId = 1 : nat64 })",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getRedeemedFunnaiTransactionBlockAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getRedeemedFunnaiTransactionBlockAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getRedeemedFunnaiTransactionBlockAdmin",
        canister_argument="(record { paymentTransactionBlockId = 1 : nat64 })",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getRedeemedFunnaiTransactionBlocksAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getRedeemedFunnaiTransactionBlocksAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getRedeemedFunnaiTransactionBlocksAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__removeRedeemedFunnaiTransactionBlockAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test removeRedeemedFunnaiTransactionBlockAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="removeRedeemedFunnaiTransactionBlockAdmin",
        canister_argument="(record { paymentTransactionBlockId = 1 : nat64 })",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


# =============================================================================
# Canister Management Endpoints
# =============================================================================


def test__addOfficialCanister_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test addOfficialCanister - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="addOfficialCanister",
        canister_argument='(record { address = "aaaaa-aa"; subnet = "test-subnet"; canisterType = variant { Challenger } })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getSharedServiceCanistersAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getSharedServiceCanistersAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getSharedServiceCanistersAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__removeSharedServiceCanisterAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test removeSharedServiceCanisterAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="removeSharedServiceCanisterAdmin",
        canister_argument='(record { canisterId = "aaaaa-aa" })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getOfficialChallengerCanisters_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getOfficialChallengerCanisters - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getOfficialChallengerCanisters",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__addMainerAgentCanisterAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test addMainerAgentCanisterAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="addMainerAgentCanisterAdmin",
        canister_argument='(record { address = "aaaaa-aa"; subnet = "test-subnet"; canisterType = variant { MainerAgent = variant { ShareAgent } }; creationTimestamp = 0 : nat64; createdBy = principal "aaaaa-aa"; ownedBy = principal "aaaaa-aa"; status = variant { Unlocked }; mainerConfig = record { mainerAgentCanisterType = variant { ShareAgent }; selectedLLM = null; cyclesForMainer = 0 : nat; subnetCtrl = "test"; subnetLlm = "test" } })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getMainerAgentCanistersForUserAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getMainerAgentCanistersForUserAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getMainerAgentCanistersForUserAdmin",
        canister_argument='("aaaaa-aa")',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getNumMainerAgentCanistersForUserAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getNumMainerAgentCanistersForUserAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNumMainerAgentCanistersForUserAdmin",
        canister_argument='("aaaaa-aa")',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getNumberMainerAgentsAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getNumberMainerAgentsAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNumberMainerAgentsAdmin",
        canister_argument='(record { mainerType = variant { Own } })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


# =============================================================================
# Cycles Flow Endpoints
# =============================================================================


def test__getCyclesFlowAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getCyclesFlowAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getCyclesFlowAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__setCyclesFlowAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setCyclesFlowAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setCyclesFlowAdmin",
        canister_argument="(record { cyclesCreateMainerMarginGs = opt (1000000 : nat); cyclesCreatemMainerMarginMc = null; cyclesCreateMainerLlmTargetBalance = null; costCreateMainerCtrl = null; costCreateMainerLlm = null; costCreateMcMainerCtrl = null; costCreateMcMainerLlm = null; costUpgradeMainerCtrl = null })",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getMainerCyclesUsedPerResponse_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getMainerCyclesUsedPerResponse - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getMainerCyclesUsedPerResponse",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getRewardPerChallengeAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getRewardPerChallengeAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getRewardPerChallengeAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


# =============================================================================
# Additional Admin Query Endpoints
# =============================================================================


def test__getNumOpenSubmissionsForOpenChallengesAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getNumOpenSubmissionsForOpenChallengesAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNumOpenSubmissionsForOpenChallengesAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getOpenSubmissionsForOpenChallengesAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getOpenSubmissionsForOpenChallengesAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getOpenSubmissionsForOpenChallengesAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


# =============================================================================
# Admin Maintenance Endpoints
# =============================================================================


def test__cleanUnlockedMainerStoragesAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test cleanUnlockedMainerStoragesAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="cleanUnlockedMainerStoragesAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__cleanOpenSubmissionsQueueAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test cleanOpenSubmissionsQueueAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="cleanOpenSubmissionsQueueAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__cleanSubmissionsAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test cleanSubmissionsAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="cleanSubmissionsAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__archiveSubmissionsAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test archiveSubmissionsAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="archiveSubmissionsAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__initializeOpenSubmissionsQueueAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test initializeOpenSubmissionsQueueAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="initializeOpenSubmissionsQueueAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__backupMainersAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test backupMainersAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="backupMainersAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


# =============================================================================
# Test Admin Endpoints
# =============================================================================


def test__testDisbursementToTreasuryAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test testDisbursementToTreasuryAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="testDisbursementToTreasuryAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__testMainerCodeIntegrityAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test testMainerCodeIntegrityAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="testMainerCodeIntegrityAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__disburseIcpToTreasuryAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test disburseIcpToTreasuryAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="disburseIcpToTreasuryAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__deriveNewMainerAgentCanisterWasmHashAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test deriveNewMainerAgentCanisterWasmHashAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="deriveNewMainerAgentCanisterWasmHashAdmin",
        canister_argument='(record { address = "aaaaa-aa"; textNote = "test" })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


# =============================================================================
# Upload/Download Endpoints (Prompt Cache)
# =============================================================================


def test__startUploadMainerPromptCache_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test startUploadMainerPromptCache - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="startUploadMainerPromptCache",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__uploadMainerPromptCacheBytesChunk_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test uploadMainerPromptCacheBytesChunk - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="uploadMainerPromptCacheBytesChunk",
        canister_argument='(record { mainerPromptId = "test"; chunkID = 0 : nat; bytesChunk = blob "\\00\\01\\02" })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__finishUploadMainerPromptCache_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test finishUploadMainerPromptCache - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="finishUploadMainerPromptCache",
        canister_argument='(record { mainerPromptId = "test"; promptText = "test prompt"; promptCacheSha256 = "abc123"; promptCacheFilename = "test.bin" })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getMainerPromptInfo_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getMainerPromptInfo - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getMainerPromptInfo",
        canister_argument='("test")',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__downloadMainerPromptCacheBytesChunk_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test downloadMainerPromptCacheBytesChunk - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="downloadMainerPromptCacheBytesChunk",
        canister_argument='(record { mainerPromptId = "test"; chunkID = 0 : nat })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__startUploadJudgePromptCache_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test startUploadJudgePromptCache - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="startUploadJudgePromptCache",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__uploadJudgePromptCacheBytesChunk_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test uploadJudgePromptCacheBytesChunk - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="uploadJudgePromptCacheBytesChunk",
        canister_argument='(record { judgePromptId = "test"; chunkID = 0 : nat; bytesChunk = blob "\\00\\01\\02" })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__finishUploadJudgePromptCache_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test finishUploadJudgePromptCache - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="finishUploadJudgePromptCache",
        canister_argument='(record { judgePromptId = "test"; promptText = "test prompt"; promptCacheSha256 = "abc123"; promptCacheFilename = "test.bin" })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getJudgePromptInfo_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getJudgePromptInfo - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getJudgePromptInfo",
        canister_argument='("test")',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__downloadJudgePromptCacheBytesChunk_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test downloadJudgePromptCacheBytesChunk - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="downloadJudgePromptCacheBytesChunk",
        canister_argument='(record { judgePromptId = "test"; chunkID = 0 : nat })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


# =============================================================================
# Challenge Management Endpoints
# =============================================================================


def test__setInitialChallengeTopics_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setInitialChallengeTopics - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setInitialChallengeTopics",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__addChallengeTopic_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test addChallengeTopic - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="addChallengeTopic",
        canister_argument='(record { challengeTopic = "Test Topic"; challengePrompt = "Test prompt" })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getRandomOpenChallengeTopicAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getRandomOpenChallengeTopicAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getRandomOpenChallengeTopicAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getRandomOpenChallengeAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getRandomOpenChallengeAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getRandomOpenChallengeAdmin",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


# =============================================================================
# Complex Operations - Multi-Canister (skipped for single_canister tests)
# =============================================================================


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__addChallenge_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test addChallenge - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="addChallenge",
        canister_argument='(record { challengeTopic = "test"; challengeTopicId = "1"; challengePrompt = "test"; mainerPromptId = "1"; judgePromptId = "1" })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__getRandomOpenChallengeTopic_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getRandomOpenChallengeTopic - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getRandomOpenChallengeTopic",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__getRandomOpenChallenge_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getRandomOpenChallenge - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getRandomOpenChallenge",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__addMainerAgentCanister_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test addMainerAgentCanister - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="addMainerAgentCanister",
        canister_argument='(record { address = "aaaaa-aa"; mainerType = variant { Own }; llmCanisterId = null; status = variant { Registered }; owner = principal "aaaaa-aa"; creationTimestamp = 0 : nat64; lockedForUserPrincipal = null })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__unlockUserMainerAgent_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test unlockUserMainerAgent - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="unlockUserMainerAgent",
        canister_argument='(record { mainerType = variant { Own }; transactionBlock = 1 : nat64 })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__createUserMainerAgent_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test createUserMainerAgent - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="createUserMainerAgent",
        canister_argument='(record { mainerType = variant { Own }; transactionBlock = 1 : nat64 })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__whitelistCreateUserMainerAgent_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test whitelistCreateUserMainerAgent - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="whitelistCreateUserMainerAgent",
        canister_argument='(record { mainerType = variant { Own }; transactionBlock = 1 : nat64; whitelistCode = "test" })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__spinUpMainerControllerCanister_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test spinUpMainerControllerCanister - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="spinUpMainerControllerCanister",
        canister_argument='(record { address = "aaaaa-aa"; mainerType = variant { Own }; llmCanisterId = null; status = variant { Registered }; owner = principal "aaaaa-aa"; creationTimestamp = 0 : nat64; lockedForUserPrincipal = null })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__spinUpMainerControllerCanisterForUserAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test spinUpMainerControllerCanisterForUserAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="spinUpMainerControllerCanisterForUserAdmin",
        canister_argument='(record { address = "aaaaa-aa"; mainerType = variant { Own }; llmCanisterId = null; status = variant { Registered }; owner = principal "aaaaa-aa"; creationTimestamp = 0 : nat64; lockedForUserPrincipal = null })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__completeMainerSetupForUserAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test completeMainerSetupForUserAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="completeMainerSetupForUserAdmin",
        canister_argument='(record { address = "aaaaa-aa"; mainerType = variant { Own }; llmCanisterId = null; status = variant { Registered }; owner = principal "aaaaa-aa"; creationTimestamp = 0 : nat64; lockedForUserPrincipal = null })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__setUpMainerLlmCanister_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test setUpMainerLlmCanister - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="setUpMainerLlmCanister",
        canister_argument='(record { address = "aaaaa-aa"; mainerType = variant { Own }; llmCanisterId = null; status = variant { Registered }; owner = principal "aaaaa-aa"; creationTimestamp = 0 : nat64; lockedForUserPrincipal = null })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__addLlmCanisterToMainer_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test addLlmCanisterToMainer - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="addLlmCanisterToMainer",
        canister_argument='(record { address = "aaaaa-aa"; mainerType = variant { Own }; llmCanisterId = null; status = variant { Registered }; owner = principal "aaaaa-aa"; creationTimestamp = 0 : nat64; lockedForUserPrincipal = null })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__upgradeMainerControllerAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test upgradeMainerControllerAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="upgradeMainerControllerAdmin",
        canister_argument='(record { mainerctrlCanisterId = "aaaaa-aa" })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__reinstallMainerControllerAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test reinstallMainerControllerAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="reinstallMainerControllerAdmin",
        canister_argument='(record { mainerctrlCanisterId = "aaaaa-aa" })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__topUpCyclesForMainerAgent_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test topUpCyclesForMainerAgent - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="topUpCyclesForMainerAgent",
        canister_argument='(record { mainerctrlCanisterId = "aaaaa-aa"; transactionBlock = 1 : nat64 })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__topUpCyclesForAnyMainerAgent_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test topUpCyclesForAnyMainerAgent - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="topUpCyclesForAnyMainerAgent",
        canister_argument='(record { mainerAgentAddress = "aaaaa-aa"; paymentTransactionBlockId = 1 : nat64 })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__completeTopUpCyclesForMainerAgentAdmin_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test completeTopUpCyclesForMainerAgentAdmin - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="completeTopUpCyclesForMainerAgentAdmin",
        canister_argument='(record { mainerctrlCanisterId = "aaaaa-aa"; transactionBlock = 1 : nat64 })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__topUpCyclesForMainerAgentWithFunnai_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test topUpCyclesForMainerAgentWithFunnai - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="topUpCyclesForMainerAgentWithFunnai",
        canister_argument='(record { mainerctrlCanisterId = "aaaaa-aa"; transactionBlock = 1 : nat64 })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__submitChallengeResponse_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test submitChallengeResponse - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="submitChallengeResponse",
        canister_argument='(record { challengeId = "test"; response = "test response"; mainerAgentCanisterId = "aaaaa-aa" })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__getNextSubmissionToJudge_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getNextSubmissionToJudge - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getNextSubmissionToJudge",
        canister_argument="()",
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


@pytest.mark.skipif(TEST_TYPE == "single_canister", reason="Requires multi-canister setup")
def test__addScoredResponse_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test addScoredResponse - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="addScoredResponse",
        canister_argument='(record { challengeId = "test"; submissionId = "test"; score = 80; judgeCanisterId = "aaaaa-aa" })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__getScoreForSubmission_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test getScoreForSubmission - anonymous caller should be rejected."""
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="getScoreForSubmission",
        canister_argument='(record { challengeId = "test"; submissionId = "test" })',
        network=network,
    )
    expected_response = "(variant { Err = variant { Unauthorized } })"
    assert response == expected_response


def test__isCallerMainerOwnedBy_anonymous(network: str, identity_anonymous: dict) -> None:
    """Test isCallerMainerOwnedBy - anonymous caller gets false, never a trap.

    This endpoint is deliberately not admin gated: the caller is a mAIner canister,
    which is neither a controller of GameState nor a role holder on it. It is safe
    because the mAIner is identified by msg.caller, so a caller can only ever ask
    about itself.
    """
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="isCallerMainerOwnedBy",
        canister_argument=f'(principal "{identity_anonymous["principal"]}")',
        network=network,
    )
    assert response == "(false)"


def test__isCallerMainerOwnedBy_non_mainer_caller(network: str, identity_default: dict) -> None:
    """Test isCallerMainerOwnedBy - a caller that is not a registered mAIner gets false.

    The default identity is not a mAIner agent canister, so the address lookup misses
    and the answer is false regardless of the principal passed in.
    """
    response = call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method="isCallerMainerOwnedBy",
        canister_argument=f'(principal "{identity_default["principal"]}")',
        network=network,
    )
    assert response == "(false)"

# =============================================================================
# Cycles for dApps
# =============================================================================

CYCLES_RECIPIENT = '(variant { Canister = principal "ryjl3-tyaaa-aaaaa-aaaba-cai" })'


def call(method: str, argument: str, network: str) -> str:
    return call_canister_api(
        dfx_json_path=DFX_JSON_PATH,
        canister_name=CANISTER_NAME,
        canister_method=method,
        canister_argument=argument,
        network=network,
    )


@pytest.mark.parametrize(
    "method, argument",
    [
        ("buyCycles", f"(record {{ recipient = {CYCLES_RECIPIENT[1:-1]}; amountE8s = 100_000_000 : nat; fromSubaccount = null }})"),
        ("addCyclesRecipientAdmin", f'(record {{ recipient = {CYCLES_RECIPIENT[1:-1]}; name = "test" }})'),
        ("removeCyclesRecipientAdmin", CYCLES_RECIPIENT),
        ("setCyclesRecipientEnabledAdmin", f"(record {{ recipient = {CYCLES_RECIPIENT[1:-1]}; enabled = false }})"),
        ("getCyclesRecipientsAdmin", "()"),
        ("setCyclesRecipientAccessAdmin", "(variant { Open })"),
        ("togglePauseCyclesTopupAdmin", "()"),
        ("setCyclesTopupLimitsAdmin", "(record { minE8s = 1 : nat; maxE8s = 2 : nat })"),
        ("refreshIcpXdrRateAdmin", "()"),
        ("getCyclesSalesAdmin", "()"),
        ("retryCyclesSaleAdmin", "(1 : nat64)"),
        ("getCyclesSalesBalanceAdmin", "()"),
        ("closeCyclesSaleAdmin", "(1 : nat64)"),
        ("getClosedCyclesSalesAdmin", "()"),
    ],
)
def test__cycles_for_dapps_anonymous(network: str, identity_anonymous: dict, method: str, argument: str) -> None:
    """Every cycles-for-dApps endpoint rejects the anonymous caller."""
    assert call(method, argument, network) == "(variant { Err = variant { Unauthorized } })"


def test__cyclesRecipient_registry(network: str) -> None:
    """Add, list, disable and remove a cycles recipient."""
    response = call("addCyclesRecipientAdmin", f'(record {{ recipient = {CYCLES_RECIPIENT[1:-1]}; name = "test" }})', network)
    assert "variant { Ok" in response
    response = call("getCyclesRecipientsAdmin", "()", network)
    assert 'principal "ryjl3-tyaaa-aaaaa-aaaba-cai"' in response and "enabled = true" in response
    response = call("setCyclesRecipientEnabledAdmin", f"(record {{ recipient = {CYCLES_RECIPIENT[1:-1]}; enabled = false }})", network)
    assert "variant { Ok" in response
    response = call("getCyclesRecipientsAdmin", "()", network)
    assert "enabled = false" in response
    response = call("addCyclesRecipientAdmin", f'(record {{ recipient = {CYCLES_RECIPIENT[1:-1]}; name = "renamed" }})', network)
    assert "You renamed cycles recipient" in response and "(enabled: false)" in response
    response = call("getCyclesRecipientsAdmin", "()", network)
    assert '"renamed"' in response and "enabled = false" in response
    response = call("removeCyclesRecipientAdmin", CYCLES_RECIPIENT, network)
    assert "variant { Ok" in response
    response = call("removeCyclesRecipientAdmin", CYCLES_RECIPIENT, network)
    assert response == "(variant { Err = variant { InvalidId } })"


def test__addCyclesRecipientAdmin_not_a_canister(network: str, identity_default: dict) -> None:
    """A user principal is not a canister that can receive cycles."""
    response = call("addCyclesRecipientAdmin", f'(record {{ recipient = variant {{ Canister = principal "{identity_default["principal"]}" }}; name = "test" }})', network)
    assert "is not a canister that can receive cycles" in response


def test__addCyclesRecipientAdmin_bad_subaccount(network: str, identity_default: dict) -> None:
    """A cycles ledger subaccount must be 32 bytes."""
    response = call("addCyclesRecipientAdmin", f'(record {{ recipient = variant {{ Account = record {{ owner = principal "{identity_default["principal"]}"; subaccount = opt blob "\\01" }} }}; name = "test" }})', network)
    assert "A subaccount must be 32 bytes" in response


def test__setCyclesRecipientAccessAdmin(network: str) -> None:
    """Switch the access mode to Open and back to Whitelist."""
    assert "variant { Ok" in call("setCyclesRecipientAccessAdmin", "(variant { Open })", network)
    assert "variant { Ok" in call("setCyclesRecipientAccessAdmin", "(variant { Whitelist })", network)


def test__togglePauseCyclesTopupAdmin(network: str) -> None:
    """Toggling the pause flag twice restores it."""
    first = call("togglePauseCyclesTopupAdmin", "()", network)
    second = call("togglePauseCyclesTopupAdmin", "()", network)
    assert "variant { Ok" in first and "variant { Ok" in second
    assert ("true" in first) != ("true" in second)


def test__setCyclesTopupLimitsAdmin(network: str) -> None:
    """Limits must satisfy 0.01 ICP <= min <= max <= 100 ICP."""
    assert "<= minE8s <= maxE8s <=" in call("setCyclesTopupLimitsAdmin", "(record { minE8s = 999_999 : nat; maxE8s = 1_000_000 : nat })", network)
    assert "<= minE8s <= maxE8s <=" in call("setCyclesTopupLimitsAdmin", "(record { minE8s = 2_000_000 : nat; maxE8s = 1_000_000 : nat })", network)
    assert "<= minE8s <= maxE8s <=" in call("setCyclesTopupLimitsAdmin", "(record { minE8s = 1_000_000 : nat; maxE8s = 10_000_000_001 : nat })", network)
    response = call("setCyclesTopupLimitsAdmin", "(record { minE8s = 10_000_000 : nat; maxE8s = 1_000_000_000 : nat })", network)
    assert "variant { Ok" in response


def test__buyCycles_not_whitelisted(network: str) -> None:
    """A canister that is not a registered cycles recipient is refused in Whitelist mode, before any payment."""
    response = call("buyCycles", f"(record {{ recipient = {CYCLES_RECIPIENT[1:-1]}; amountE8s = 100_000_000 : nat; fromSubaccount = null }})", network)
    assert "is not whitelisted" in response


def test__buyCycles_amount_out_of_range(network: str) -> None:
    """buyCycles refuses an amount below the minimum before taking any payment."""
    call("addCyclesRecipientAdmin", f'(record {{ recipient = {CYCLES_RECIPIENT[1:-1]}; name = "test" }})', network)
    try:
        response = call("buyCycles", f"(record {{ recipient = {CYCLES_RECIPIENT[1:-1]}; amountE8s = 1 : nat; fromSubaccount = null }})", network)
        assert "The amount must be between" in response
    finally:
        call("removeCyclesRecipientAdmin", CYCLES_RECIPIENT, network)


def test__getCyclesTopupStats(network: str) -> None:
    """The stats are public."""
    response = call("getCyclesTopupStats", "()", network)
    assert "variant { Ok = record {" in response and "cyclesSold" in response


def test__getCyclesSalesAdmin(network: str) -> None:
    """No buyCycles payment is waiting to be settled."""
    assert call("getCyclesSalesAdmin", "()", network) == "(variant { Ok = vec {} })"


def test__getClosedCyclesSalesAdmin(network: str) -> None:
    """No buyCycles sale has been closed."""
    assert call("getClosedCyclesSalesAdmin", "()", network) == "(variant { Ok = vec {} })"


def test__retryCyclesSaleAdmin_unknown(network: str) -> None:
    """Retrying a sale that doesn't exist is refused."""
    assert call("retryCyclesSaleAdmin", "(123_456_789 : nat64)", network) == "(variant { Err = variant { InvalidId } })"


def test__closeCyclesSaleAdmin_unknown(network: str) -> None:
    """Closing a sale that doesn't exist is refused."""
    assert call("closeCyclesSaleAdmin", "(123_456_789 : nat64)", network) == "(variant { Err = variant { InvalidId } })"


# =============================================================================
# Automatic top-ups of the protocol canisters
# =============================================================================

NOT_A_LOCAL_CANISTER = "ryjl3-tyaaa-aaaaa-aaaba-cai"


def auto_topup_target(canister_id: str, threshold: str, topup: str) -> str:
    return f'(record {{ canisterId = principal "{canister_id}"; name = "test"; thresholdCycles = {threshold} : nat; topupCycles = {topup} : nat }})'


def skip_unless_local(network: str) -> None:
    if network != "local":
        pytest.skip("changes the auto top-up targets, schedule or controllers")


def dfx_update_settings(*args: str) -> None:
    subprocess.run(["dfx", "canister", "update-settings", CANISTER_NAME, *args], cwd=DFX_JSON_PATH.parent, check=True)


@pytest.mark.parametrize(
    "method, argument",
    [
        ("setAutoTopupTargetAdmin", auto_topup_target(NOT_A_LOCAL_CANISTER, "1", "1")),
        ("removeAutoTopupTargetAdmin", f'(principal "{NOT_A_LOCAL_CANISTER}")'),
        ("setAutoTopupIntervalAdmin", "(21_600 : nat)"),
        ("startAutoTopupTimerAdmin", "()"),
        ("stopAutoTopupTimerAdmin", "()"),
        ("runAutoTopupAdmin", "()"),
        ("getAutoTopupAdmin", "()"),
    ],
)
def test__auto_topup_anonymous(network: str, identity_anonymous: dict, method: str, argument: str) -> None:
    """Every auto top-up endpoint rejects the anonymous caller."""
    assert call(method, argument, network) == "(variant { Err = variant { Unauthorized } })"


def test__setAutoTopupTargetAdmin_limits(network: str) -> None:
    """A target needs a threshold of at most 25 T, and a top-up between 1 cycle and 5 T."""
    skip_unless_local(network)
    for threshold, topup in [("0", "1"), ("25_000_000_000_001", "1"), ("1", "0"), ("1", "5_000_000_000_001")]:
        assert "Need 0 < thresholdCycles" in call("setAutoTopupTargetAdmin", auto_topup_target(NOT_A_LOCAL_CANISTER, threshold, topup), network)


def test__autoTopupTimer(network: str) -> None:
    """The interval is at least 10 minutes; the timer starts and stops by hand."""
    skip_unless_local(network)
    assert "Need intervalSeconds >= 600" in call("setAutoTopupIntervalAdmin", "(599 : nat)", network)
    assert "variant { Ok" in call("setAutoTopupIntervalAdmin", "(600 : nat)", network)
    assert "timerActive = false" in call("getAutoTopupAdmin", "()", network)
    try:
        assert "variant { Ok" in call("startAutoTopupTimerAdmin", "()", network)
        response = call("getAutoTopupAdmin", "()", network)
        assert "timerActive = true" in response and "intervalSeconds = 600" in response
    finally:
        assert "variant { Ok" in call("stopAutoTopupTimerAdmin", "()", network)
        call("setAutoTopupIntervalAdmin", "(21_600 : nat)", network)
    assert "timerActive = false" in call("getAutoTopupAdmin", "()", network)


def test__autoTopupTarget_list(network: str) -> None:
    """Add, update and remove a target."""
    skip_unless_local(network)
    assert "You added auto top-up target" in call("setAutoTopupTargetAdmin", auto_topup_target(NOT_A_LOCAL_CANISTER, "1", "1"), network)
    assert "You updated auto top-up target" in call("setAutoTopupTargetAdmin", auto_topup_target(NOT_A_LOCAL_CANISTER, "2", "3"), network)
    response = call("getAutoTopupAdmin", "()", network)
    assert response.count(f'principal "{NOT_A_LOCAL_CANISTER}"') == 1 and "thresholdCycles = 2" in response
    assert "variant { Ok" in call("removeAutoTopupTargetAdmin", f'(principal "{NOT_A_LOCAL_CANISTER}")', network)
    assert call("removeAutoTopupTargetAdmin", f'(principal "{NOT_A_LOCAL_CANISTER}")', network) == "(variant { Err = variant { InvalidId } })"


def test__runAutoTopupAdmin_unreadable_balance(network: str) -> None:
    """A target whose balance GameState can't read is logged as an error and gets nothing."""
    skip_unless_local(network)
    call("setAutoTopupTargetAdmin", auto_topup_target(NOT_A_LOCAL_CANISTER, "1_000_000_000_000", "1_000_000_000"), network)
    try:
        response = call("runAutoTopupAdmin", "()", network)
        assert "Reading the balance failed" in response and "sentCycles = 0" in response
        assert "Reading the balance failed" in call("getAutoTopupAdmin", "()", network)
    finally:
        call("removeAutoTopupTargetAdmin", f'(principal "{NOT_A_LOCAL_CANISTER}")', network)


def test__runAutoTopupAdmin_tops_up(network: str) -> None:
    """GameState tops up a target below its threshold, but never below its own buffer.

    GameState is made its own controller so that it can read its own balance; the top-up goes to itself.
    """
    skip_unless_local(network)
    game_state = call("getCanisterPrincipal", "()", network)[2:-2]
    dfx_update_settings("--add-controller", game_state)
    call("setAutoTopupTargetAdmin", auto_topup_target(game_state, "25_000_000_000_000", "1_000_000_000"), network)
    try:
        assert "variant { Ok" in call("setProtocolCyclesBalanceBuffer", "(1_000_000_000 : nat)", network)
        response = call("runAutoTopupAdmin", "()", network)
        match = re.search(r"balanceCycles = opt \(?([\d_]+)", response)
        assert match, f"no balanceCycles in {response}"
        balance = int(match.group(1).replace("_", ""))
        assert balance < 25_000_000_000_000, f"the test needs GameState below the 25 T threshold, it holds {balance}"
        assert "below its buffer" in response and "sentCycles = 0" in response
        assert "variant { Ok" in call("setProtocolCyclesBalanceBuffer", "(0 : nat)", network)
        response = call("runAutoTopupAdmin", "()", network)
        assert "sentCycles = 1_000_000_000" in response and "error = null" in response
        assert "sentCycles = 1_000_000_000" in call("getAutoTopupAdmin", "()", network)
    finally:
        call("setProtocolCyclesBalanceBuffer", "(400 : nat)", network)
        call("removeAutoTopupTargetAdmin", f'(principal "{game_state}")', network)
        dfx_update_settings("--remove-controller", game_state)


# =============================================================================
# Rewards and payouts that failed (the money paths are in ../test_payments)
# =============================================================================


@pytest.mark.parametrize(
    "method, argument",
    [
        ("getUnpaidRewardsAdmin", "()"),
        ("sendUnpaidRewardsAdmin", "()"),
        ("resolveUnpaidRewardsAdmin", '(record { ids = vec { 1 : nat }; isPaid = true; note = "" })'),
        ("getFailedTeamPayoutsAdmin", "()"),
        ("closeFailedTeamPayoutAdmin", '(record { paymentTransactionBlockId = 1 : nat64; note = "" })'),
        ("getClosedPayoutsAdmin", "()"),
        ("setMinimumMainerTopUpAdmin", "(0 : nat)"),
        ("closeMainerTransferFailureAdmin", '(record { transactionId = 1 : nat; note = "" })'),
    ],
)
def test__payouts_and_minimum_top_up_anonymous(network: str, identity_anonymous: dict, method: str, argument: str) -> None:
    assert call(method, argument, network) == "(variant { Err = variant { Unauthorized } })"
