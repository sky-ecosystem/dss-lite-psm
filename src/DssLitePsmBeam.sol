// SPDX-FileCopyrightText: © 2026 Dai Foundation <www.daifoundation.org>
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU Affero General Public License for more details.
//
// You should have received a copy of the GNU Affero General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/>.
pragma solidity ^0.8.16;

interface DssLitePsmLike {
    function HALTED() external view returns (uint256);
    function tin() external view returns (uint256);
    function tout() external view returns (uint256);
    function buf() external view returns (uint256);
    function file(bytes32, uint256) external;
}

/**
 * @title Bounded External Access Module (BEAM) for a `DssLitePsm` instance.
 * @notice Lets a facilitator update `tin`, `tout` and `buf` of a `DssLitePsm`, within boundaries set by governance.
 * @dev Provides controlled access to the parameters with:
 *      - Configurable min/max bounds and step size for each parameter;
 *      - A cooldown period between updates.
 * @dev Governance is expected to `rely` this contract on `psm`.
 * @dev A flow halted in `psm` (`tin` or `tout` set to `HALTED`) can neither be resumed nor caused by this contract.
 */
contract DssLitePsmBeam {
    /// @notice Constraints for a `psm` parameter.
    /// @dev All values have the same precision as the parameter itself (`wad`).
    struct Cfg {
        uint256 min;  // Minimum allowed value.
        uint256 max;  // Maximum allowed value.
        uint256 step; // Maximum allowed change per update. Zero means the parameter cannot be changed.
    }

    /// @notice The `DssLitePsm` instance managed by this contract.
    DssLitePsmLike public immutable psm;
    /// @notice Special value for `tin` and/or `tout` in `psm` indicating that swaps are halted.
    uint256 public immutable HALTED;

    /// @notice Addresses with admin access on this contract. `wards[usr]`.
    mapping(address => uint256) public wards;
    /// @notice Addresses with permission to update parameters (facilitators). `buds[usr]`.
    mapping(address => uint256) public buds;
    /// @notice Constraints for `psm.tin`.
    Cfg public tinCfg;
    /// @notice Constraints for `psm.tout`.
    Cfg public toutCfg;
    /// @notice Constraints for `psm.buf`.
    Cfg public bufCfg;
    /// @notice Cooldown period between `set()` calls. [seconds].
    uint64 public tau;
    /// @notice Last time `set()` was called. [Unix timestamp].
    uint128 public toc;

    /// @dev `wad` precision.
    uint256 internal constant WAD = 10 ** 18;

    /**
     * @notice `usr` was granted admin access.
     * @param usr The user address.
     */
    event Rely(address indexed usr);
    /**
     * @notice `usr` admin access was revoked.
     * @param usr The user address.
     */
    event Deny(address indexed usr);
    /**
     * @notice `usr` was granted permission to update parameters.
     * @param usr The user address.
     */
    event Kiss(address indexed usr);
    /**
     * @notice Permission revoked for `usr` to update parameters.
     * @param usr The user address.
     */
    event Diss(address indexed usr);
    /**
     * @notice A contract parameter was updated.
     * @param what The changed parameter name. ["tau", "toc"].
     * @param data The new value of the parameter.
     */
    event File(bytes32 indexed what, uint256 data);
    /**
     * @notice A constraint for a `psm` parameter was updated.
     * @param id The `psm` parameter identifier. ["tin", "tout", "buf"].
     * @param what The changed constraint name. ["min", "max", "step"].
     * @param data The new value of the constraint.
     */
    event File(bytes32 indexed id, bytes32 indexed what, uint256 data);
    /**
     * @notice `set()` was executed.
     * @dev The values are the ones in `psm` after the call, regardless of which of them have actually changed.
     * @param tin The fee for selling gems. [`wad`].
     * @param tout The fee for buying gems. [`wad`].
     * @param buf The buffer for pre-minted Dai. [`wad`].
     */
    event Set(uint256 tin, uint256 tout, uint256 buf);

    modifier auth() {
        require(wards[msg.sender] == 1, "DssLitePsmBeam/not-authorized");
        _;
    }

    modifier toll() {
        require(buds[msg.sender] == 1, "DssLitePsmBeam/not-facilitator");
        _;
    }

    /**
     * @param psm_ The `DssLitePsm` instance to manage.
     */
    constructor(address psm_) {
        psm = DssLitePsmLike(psm_);
        HALTED = psm.HALTED();

        wards[msg.sender] = 1;
        emit Rely(msg.sender);
    }

    /*//////////////////////////////////
               Administration
    //////////////////////////////////*/

    /**
     * @notice Grants `usr` admin access to this contract.
     * @param usr The user address.
     */
    function rely(address usr) external auth {
        wards[usr] = 1;
        emit Rely(usr);
    }

    /**
     * @notice Revokes `usr` admin access from this contract.
     * @param usr The user address.
     */
    function deny(address usr) external auth {
        wards[usr] = 0;
        emit Deny(usr);
    }

    /**
     * @notice Grants `usr` permission to update parameters.
     * @param usr The user address.
     */
    function kiss(address usr) external auth {
        buds[usr] = 1;
        emit Kiss(usr);
    }

    /**
     * @notice Revokes `usr` permission to update parameters.
     * @param usr The user address.
     */
    function diss(address usr) external auth {
        buds[usr] = 0;
        emit Diss(usr);
    }

    /**
     * @notice Updates a contract parameter.
     * @param what The changed parameter name. ["tau", "toc"].
     * @param data The new value of the parameter.
     */
    function file(bytes32 what, uint256 data) external auth {
        if (what == "tau") {
            require(data <= type(uint64).max, "DssLitePsmBeam/invalid-tau-value");
            tau = uint64(data);
        } else if (what == "toc") {
            require(data <= type(uint128).max, "DssLitePsmBeam/invalid-toc-value");
            toc = uint128(data);
        } else {
            revert("DssLitePsmBeam/file-unrecognized-param");
        }

        emit File(what, data);
    }

    /**
     * @notice Updates a constraint for a `psm` parameter.
     * @dev A parameter can only be updated through `set()` once its `step` is greater than zero.
     * @dev Constraints for `tin` and `tout` cannot exceed `WAD` (100%), so `HALTED` is always out of reach.
     * @dev When setting both `min` and `max`, the order matters: `min <= max` must hold after each call.
     * @param id The `psm` parameter identifier. ["tin", "tout", "buf"].
     * @param what The changed constraint name. ["min", "max", "step"].
     * @param data The new value of the constraint. [`wad`].
     */
    function file(bytes32 id, bytes32 what, uint256 data) external auth {
        Cfg storage cfg;
        if (id == "tin") {
            require(data <= WAD, "DssLitePsmBeam/fee-out-of-range");
            cfg = tinCfg;
        } else if (id == "tout") {
            require(data <= WAD, "DssLitePsmBeam/fee-out-of-range");
            cfg = toutCfg;
        } else if (id == "buf") {
            cfg = bufCfg;
        } else {
            revert("DssLitePsmBeam/file-unrecognized-id");
        }

        if (what == "min") {
            require(data <= cfg.max, "DssLitePsmBeam/min-too-high");
            cfg.min = data;
        } else if (what == "max") {
            require(data >= cfg.min, "DssLitePsmBeam/max-too-low");
            cfg.max = data;
        } else if (what == "step") {
            cfg.step = data;
        } else {
            revert("DssLitePsmBeam/file-unrecognized-param");
        }

        emit File(id, what, data);
    }

    /*//////////////////////////////////
                 Execution
    //////////////////////////////////*/

    /**
     * @notice Updates `tin`, `tout` and `buf` in `psm`.
     * @dev A value equal to the current one in `psm` leaves the parameter untouched and is not checked at all.
     * @dev Any call starts a new cooldown period, regardless of how many parameters have actually changed.
     * @dev If the current value of a parameter lies outside `[min, max]`, the change is measured from the nearest
     *      bound.
     * @dev Changing `buf` does not mint or burn Dai by itself. The permissionless `psm.fill()` and `psm.trim()` do.
     * @dev Reverts if:
     *      - The caller is not a facilitator (DssLitePsmBeam/not-facilitator);
     *      - The cooldown period has not elapsed (DssLitePsmBeam/too-early);
     *      or, for any parameter being changed, if:
     *      - The flow controlled by the parameter is halted in `psm` (DssLitePsmBeam/halted);
     *      - The parameter is not configured, i.e. `step` is zero (DssLitePsmBeam/param-not-configured);
     *      - The new value is lower than `min` (DssLitePsmBeam/below-min);
     *      - The new value is greater than `max` (DssLitePsmBeam/above-max);
     *      - The change is greater than `step` (DssLitePsmBeam/delta-above-step).
     * @param tin The new fee for selling gems. [`wad`].
     * @param tout The new fee for buying gems. [`wad`].
     * @param buf The new buffer for pre-minted Dai. [`wad`].
     */
    function set(uint256 tin, uint256 tout, uint256 buf) external toll {
        require(block.timestamp >= tau + toc, "DssLitePsmBeam/too-early");
        toc = uint128(block.timestamp);

        uint256 tin_ = psm.tin();
        if (tin != tin_) {
            // Halting swaps is an emergency action. Resuming them is up to governance only.
            require(tin_ != HALTED, "DssLitePsmBeam/halted");
            _set("tin", tinCfg, tin_, tin);
        }

        uint256 tout_ = psm.tout();
        if (tout != tout_) {
            require(tout_ != HALTED, "DssLitePsmBeam/halted");
            _set("tout", toutCfg, tout_, tout);
        }

        uint256 buf_ = psm.buf();
        if (buf != buf_) {
            _set("buf", bufCfg, buf_, buf);
        }

        emit Set(tin, tout, buf);
    }

    /**
     * @notice Checks the constraints for a parameter and updates it in `psm`.
     * @param what The `psm` parameter name. ["tin", "tout", "buf"].
     * @param cfg The constraints for the parameter.
     * @param oldValue The current value of the parameter.
     * @param newValue The new value of the parameter.
     */
    function _set(bytes32 what, Cfg memory cfg, uint256 oldValue, uint256 newValue) internal {
        require(cfg.step > 0, "DssLitePsmBeam/param-not-configured");
        require(newValue >= cfg.min, "DssLitePsmBeam/below-min");
        require(newValue <= cfg.max, "DssLitePsmBeam/above-max");

        if (oldValue < cfg.min) {
            oldValue = cfg.min;
        } else if (oldValue > cfg.max) {
            oldValue = cfg.max;
        }

        uint256 delta = newValue > oldValue ? newValue - oldValue : oldValue - newValue;
        require(delta <= cfg.step, "DssLitePsmBeam/delta-above-step");

        psm.file(what, newValue);
    }
}
