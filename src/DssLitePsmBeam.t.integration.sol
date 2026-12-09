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

import "dss-test/DssTest.sol";
import {DssInstance} from "dss-test/MCD.sol";
import {ChainlogAbstract} from "dss-interfaces/Interfaces.sol";
import {DssLitePsm} from "src/DssLitePsm.sol";
import {DssLitePsmMom} from "src/DssLitePsmMom.sol";
import {DssLitePsmBeam} from "src/DssLitePsmBeam.sol";
import {DssLitePsmDeploy, DssLitePsmBeamDeployParams} from "./deployment/DssLitePsmDeploy.sol";
import {DssLitePsmInit, DssLitePsmBeamInitConfig, DssLitePsmBeamParamConfig} from "./deployment/DssLitePsmInit.sol";

interface ProxyLike {
    function exec(address usr, bytes memory fax) external returns (bytes memory out);
}

contract InitCaller {
    function init(DssInstance memory dss, address beam, DssLitePsmBeamInitConfig memory cfg) external {
        DssLitePsmInit.initBeam(dss, beam, cfg);
    }
}

contract DssLitePsmBeamTest is DssTest {
    address constant CHAINLOG = 0xdA0Ab1e0017DEbCd72Be8599041a2aa3bA7e740F;
    bytes32 constant ILK = "LITE-PSM-USDC-A";
    bytes32 constant PSM_MOM_KEY = "LITE_PSM_MOM";
    bytes32 constant PSM_KEY = "MCD_LITE_PSM_USDC_A";
    bytes32 constant BEAM_KEY = "MCD_LITE_PSM_USDC_A_BEAM";

    bytes32 constant TIN = "tin";
    bytes32 constant TOUT = "tout";
    bytes32 constant BUF = "buf";

    uint256 constant TAU = 1 days;

    uint256 constant TIN_MIN = 0;
    uint256 constant TIN_MAX = 0.01 ether; // 1%
    uint256 constant TIN_STEP = 0.001 ether; // 0.1%
    uint256 constant TOUT_MIN = 0.0001 ether; // 0.01%
    uint256 constant TOUT_MAX = 0.02 ether; // 2%
    uint256 constant TOUT_STEP = 0.002 ether; // 0.2%
    uint256 constant BUF_MIN = 50_000_000 ether;
    uint256 constant BUF_MAX = 400_000_000 ether;
    uint256 constant BUF_STEP = 100_000_000 ether;

    uint256 constant INITIAL_TIN = 0.001 ether;
    uint256 constant INITIAL_TOUT = 0.002 ether;
    uint256 constant INITIAL_BUF = 200_000_000 ether;

    DssInstance dss;
    address pause;
    address pauseProxy;
    DssLitePsm psm;
    DssLitePsmMom mom;
    DssLitePsmBeam beam;
    InitCaller caller;
    address bud = makeAddr("Facilitator");
    uint256 HALTED;

    event Kiss(address indexed usr);
    event Diss(address indexed usr);
    event File(bytes32 indexed id, bytes32 indexed what, uint256 data);
    event Set(uint256 tin, uint256 tout, uint256 buf);

    function setUp() public {
        vm.createSelectFork("mainnet");

        // Only the chainlog is required by the init lib.
        dss.chainlog = ChainlogAbstract(CHAINLOG);
        pause = dss.chainlog.getAddress("MCD_PAUSE");
        pauseProxy = dss.chainlog.getAddress("MCD_PAUSE_PROXY");
        psm = DssLitePsm(dss.chainlog.getAddress(PSM_KEY));
        mom = DssLitePsmMom(dss.chainlog.getAddress(PSM_MOM_KEY));
        HALTED = psm.HALTED();

        // Start from known values, regardless of the ones currently set on Mainnet.
        vm.startPrank(pauseProxy);
        psm.file("tin", INITIAL_TIN);
        psm.file("tout", INITIAL_TOUT);
        psm.file("buf", INITIAL_BUF);
        vm.stopPrank();

        caller = new InitCaller();

        beam = DssLitePsmBeam(
            DssLitePsmDeploy.deployBeam(
                DssLitePsmBeamDeployParams({deployer: address(this), owner: pauseProxy, psm: address(psm)})
            )
        );

        vm.label(CHAINLOG, "Chainlog");
        vm.label(pauseProxy, "PauseProxy");
        vm.label(address(psm), "LitePsm");
        vm.label(address(mom), "LitePsmMom");
        vm.label(address(beam), "LitePsmBeam");

        // Simulate a spell casting
        vm.prank(pause);
        ProxyLike(pauseProxy).exec(address(caller), abi.encodeCall(caller.init, (dss, address(beam), _cfg())));
    }

    function _cfg() internal view returns (DssLitePsmBeamInitConfig memory cfg) {
        address[] memory buds = new address[](1);
        buds[0] = bud;

        cfg = DssLitePsmBeamInitConfig({
            psmKey: PSM_KEY,
            beamKey: BEAM_KEY,
            buds: buds,
            tau: TAU,
            tin: DssLitePsmBeamParamConfig({min: TIN_MIN, max: TIN_MAX, step: TIN_STEP}),
            tout: DssLitePsmBeamParamConfig({min: TOUT_MIN, max: TOUT_MAX, step: TOUT_STEP}),
            buf: DssLitePsmBeamParamConfig({min: BUF_MIN, max: BUF_MAX, step: BUF_STEP})
        });
    }

    /// @dev Changes a single param, passing the current values for the other ones.
    function _args(bytes32 id, uint256 data) internal view returns (uint256 tin, uint256 tout, uint256 buf) {
        tin = id == TIN ? data : psm.tin();
        tout = id == TOUT ? data : psm.tout();
        buf = id == BUF ? data : psm.buf();
    }

    function _set(bytes32 id, uint256 data) internal {
        (uint256 tin, uint256 tout, uint256 buf) = _args(id, data);
        vm.prank(bud);
        beam.set(tin, tout, buf);
    }

    function _setReverts(bytes32 id, uint256 data, bytes memory err) internal {
        (uint256 tin, uint256 tout, uint256 buf) = _args(id, data);
        vm.expectRevert(err);
        vm.prank(bud);
        beam.set(tin, tout, buf);
    }

    function _cfgs(DssLitePsmBeam b, bytes32 id) internal view returns (uint256 min, uint256 max, uint256 step) {
        if (id == TIN) return b.tinCfg();
        if (id == TOUT) return b.toutCfg();
        return b.bufCfg();
    }

    function _assertCfg(bytes32 id, uint256 min, uint256 max, uint256 step) internal {
        (uint256 min_, uint256 max_, uint256 step_) = _cfgs(beam, id);
        assertEq(min_, min, "cfg: min mismatch");
        assertEq(max_, max, "cfg: max mismatch");
        assertEq(step_, step, "cfg: step mismatch");
    }

    function _assertPsm(uint256 tin, uint256 tout, uint256 buf) internal {
        assertEq(psm.tin(), tin, "psm: tin mismatch");
        assertEq(psm.tout(), tout, "psm: tout mismatch");
        assertEq(psm.buf(), buf, "psm: buf mismatch");
    }

    /*//////////////////////////////////
            Deployment and init
    //////////////////////////////////*/

    function testConstructor() public {
        vm.expectEmit(true, true, true, true);
        emit Rely(address(this));
        DssLitePsmBeam b = new DssLitePsmBeam(address(psm));

        assertEq(address(b.psm()), address(psm));
        assertEq(b.HALTED(), type(uint256).max);
        assertEq(b.wards(address(this)), 1);
        assertEq(b.tau(), 0);
        assertEq(b.toc(), 0);
    }

    function testDeploy() public {
        address owner = makeAddr("Owner");
        DssLitePsmBeam b = DssLitePsmBeam(
            DssLitePsmDeploy.deployBeam(
                DssLitePsmBeamDeployParams({deployer: address(this), owner: owner, psm: address(psm)})
            )
        );

        assertEq(address(b.psm()), address(psm));
        assertEq(b.wards(owner), 1);
        assertEq(b.wards(address(this)), 0);
    }

    function testInit() public {
        assertEq(address(beam.psm()), address(psm));
        assertEq(beam.HALTED(), HALTED);
        assertEq(beam.wards(pauseProxy), 1);
        assertEq(beam.wards(address(this)), 0);
        assertEq(psm.wards(address(beam)), 1);
        assertEq(beam.buds(bud), 1);
        assertEq(beam.tau(), TAU);
        assertEq(beam.toc(), 0);
        _assertCfg(TIN, TIN_MIN, TIN_MAX, TIN_STEP);
        _assertCfg(TOUT, TOUT_MIN, TOUT_MAX, TOUT_STEP);
        _assertCfg(BUF, BUF_MIN, BUF_MAX, BUF_STEP);
        assertEq(dss.chainlog.getAddress(BEAM_KEY), address(beam));
        // Init does not touch the `psm` params.
        _assertPsm(INITIAL_TIN, INITIAL_TOUT, INITIAL_BUF);
    }

    /// @dev The sanity checks come before any authed call, so there is no need to go through the pause proxy.
    function init(address beam_, DssLitePsmBeamInitConfig memory cfg) external {
        DssLitePsmInit.initBeam(dss, beam_, cfg);
    }

    function testInitRevertPsmMismatch() public {
        DssLitePsm otherPsm = new DssLitePsm(ILK, address(psm.gem()), address(psm.daiJoin()), makeAddr("OtherPocket"));
        DssLitePsmBeam b = new DssLitePsmBeam(address(otherPsm));

        vm.expectRevert("DssLitePsmInit/beam-psm-mismatch");
        this.init(address(b), _cfg());
    }

    function testInitRevertTocNotZero() public {
        DssLitePsmBeam b = new DssLitePsmBeam(address(psm));
        b.file("toc", 1);

        vm.expectRevert("DssLitePsmInit/beam-toc-not-zero");
        this.init(address(b), _cfg());
    }

    /*//////////////////////////////////
               Administration
    //////////////////////////////////*/

    function testAuth() public {
        checkAuth(address(beam), "DssLitePsmBeam");
    }

    function testAuthMethods() public {
        checkModifier(
            address(beam),
            "DssLitePsmBeam/not-authorized",
            [
                DssLitePsmBeam.kiss.selector,
                DssLitePsmBeam.diss.selector,
                bytes4(keccak256("file(bytes32,uint256)")),
                bytes4(keccak256("file(bytes32,bytes32,uint256)"))
            ]
        );
    }

    function testTollMethods() public {
        checkModifier(address(beam), "DssLitePsmBeam/not-facilitator", [DssLitePsmBeam.set.selector]);

        // Not even a ward can call `set()` unless it is also a facilitator.
        assertEq(beam.wards(pauseProxy), 1);
        vm.expectRevert("DssLitePsmBeam/not-facilitator");
        vm.prank(pauseProxy);
        beam.set(INITIAL_TIN, INITIAL_TOUT, INITIAL_BUF);
    }

    function testKissDiss() public {
        address usr = makeAddr("NewFacilitator");
        assertEq(beam.buds(usr), 0);

        vm.expectEmit(true, true, true, true);
        emit Kiss(usr);
        vm.prank(pauseProxy);
        beam.kiss(usr);
        assertEq(beam.buds(usr), 1);

        vm.prank(usr);
        beam.set(INITIAL_TIN, INITIAL_TOUT, INITIAL_BUF);

        vm.expectEmit(true, true, true, true);
        emit Diss(usr);
        vm.prank(pauseProxy);
        beam.diss(usr);
        assertEq(beam.buds(usr), 0);

        skip(TAU);
        vm.expectRevert("DssLitePsmBeam/not-facilitator");
        vm.prank(usr);
        beam.set(INITIAL_TIN, INITIAL_TOUT, INITIAL_BUF);
    }

    function testFile() public {
        checkFileUint(address(beam), "DssLitePsmBeam", ["tau", "toc"]);

        vm.prank(pauseProxy);
        beam.file("tau", type(uint64).max);
        assertEq(beam.tau(), type(uint64).max);
        vm.prank(pauseProxy);
        beam.file("toc", type(uint128).max);
        assertEq(beam.toc(), type(uint128).max);

        vm.expectRevert("DssLitePsmBeam/invalid-tau-value");
        vm.prank(pauseProxy);
        beam.file("tau", uint256(type(uint64).max) + 1);

        vm.expectRevert("DssLitePsmBeam/invalid-toc-value");
        vm.prank(pauseProxy);
        beam.file("toc", uint256(type(uint128).max) + 1);
    }

    function testFileCfg() public {
        bytes32[3] memory ids = [TIN, TOUT, BUF];

        for (uint256 i = 0; i < ids.length; i++) {
            bytes32 id = ids[i];
            DssLitePsmBeam b = new DssLitePsmBeam(address(psm));

            vm.expectEmit(true, true, true, true);
            emit File(id, "max", 0.5 ether);
            b.file(id, "max", 0.5 ether);

            vm.expectEmit(true, true, true, true);
            emit File(id, "min", 0.1 ether);
            b.file(id, "min", 0.1 ether);

            vm.expectEmit(true, true, true, true);
            emit File(id, "step", 0.2 ether);
            b.file(id, "step", 0.2 ether);

            (uint256 min, uint256 max, uint256 step) = _cfgs(b, id);
            assertEq(min, 0.1 ether);
            assertEq(max, 0.5 ether);
            assertEq(step, 0.2 ether);

            // `min == max` is allowed
            b.file(id, "min", 0.5 ether);
            b.file(id, "min", 0.1 ether);
            b.file(id, "max", 0.1 ether);
            b.file(id, "max", 0.5 ether);

            vm.expectRevert("DssLitePsmBeam/min-too-high");
            b.file(id, "min", 0.5 ether + 1);

            vm.expectRevert("DssLitePsmBeam/max-too-low");
            b.file(id, "max", 0.1 ether - 1);

            vm.expectRevert("DssLitePsmBeam/file-unrecognized-param");
            b.file(id, "an invalid value", 1);
        }
    }

    function testFileCfgRevertUnrecognizedId() public {
        vm.expectRevert("DssLitePsmBeam/file-unrecognized-id");
        vm.prank(pauseProxy);
        beam.file("vow", "max", 1);

        vm.expectRevert("DssLitePsmBeam/file-unrecognized-id");
        vm.prank(pauseProxy);
        beam.file("TIN", "max", 1);

        vm.expectRevert("DssLitePsmBeam/file-unrecognized-id");
        vm.prank(pauseProxy);
        beam.file(bytes32(0), "step", 1);
    }

    function testFileCfgFeeOutOfRange() public {
        bytes32[2] memory ids = [TIN, TOUT];
        bytes32[3] memory whats = [bytes32("min"), "max", "step"];

        for (uint256 i = 0; i < ids.length; i++) {
            // 100% is the highest fee `psm` accepts
            vm.prank(pauseProxy);
            beam.file(ids[i], "max", 1 ether);

            for (uint256 j = 0; j < whats.length; j++) {
                vm.expectRevert("DssLitePsmBeam/fee-out-of-range");
                vm.prank(pauseProxy);
                beam.file(ids[i], whats[j], 1 ether + 1);

                vm.expectRevert("DssLitePsmBeam/fee-out-of-range");
                vm.prank(pauseProxy);
                beam.file(ids[i], whats[j], HALTED);
            }
        }

        // No such constraint for `buf`
        vm.prank(pauseProxy);
        beam.file(BUF, "max", type(uint256).max);
        vm.prank(pauseProxy);
        beam.file(BUF, "min", type(uint256).max);
        vm.prank(pauseProxy);
        beam.file(BUF, "step", type(uint256).max);
        _assertCfg(BUF, type(uint256).max, type(uint256).max, type(uint256).max);
    }

    /*//////////////////////////////////
                    Set
    //////////////////////////////////*/

    function testSetSingle() public {
        vm.expectEmit(true, true, true, true);
        emit Set(INITIAL_TIN + TIN_STEP, INITIAL_TOUT, INITIAL_BUF);
        vm.prank(bud);
        beam.set(INITIAL_TIN + TIN_STEP, INITIAL_TOUT, INITIAL_BUF);
        _assertPsm(INITIAL_TIN + TIN_STEP, INITIAL_TOUT, INITIAL_BUF);
        assertEq(beam.toc(), block.timestamp);

        skip(TAU);
        vm.expectEmit(true, true, true, true);
        emit Set(INITIAL_TIN + TIN_STEP, TOUT_MIN, INITIAL_BUF);
        vm.prank(bud);
        beam.set(INITIAL_TIN + TIN_STEP, TOUT_MIN, INITIAL_BUF);
        _assertPsm(INITIAL_TIN + TIN_STEP, TOUT_MIN, INITIAL_BUF);
        assertEq(beam.toc(), block.timestamp);

        skip(TAU);
        vm.expectEmit(true, true, true, true);
        emit Set(INITIAL_TIN + TIN_STEP, TOUT_MIN, INITIAL_BUF + BUF_STEP);
        vm.prank(bud);
        beam.set(INITIAL_TIN + TIN_STEP, TOUT_MIN, INITIAL_BUF + BUF_STEP);
        _assertPsm(INITIAL_TIN + TIN_STEP, TOUT_MIN, INITIAL_BUF + BUF_STEP);
        assertEq(beam.toc(), block.timestamp);
    }

    function testSetAll() public {
        vm.expectEmit(true, true, true, true);
        emit Set(0, INITIAL_TOUT + TOUT_STEP, INITIAL_BUF - BUF_STEP);
        vm.prank(bud);
        beam.set(0, INITIAL_TOUT + TOUT_STEP, INITIAL_BUF - BUF_STEP);

        _assertPsm(0, INITIAL_TOUT + TOUT_STEP, INITIAL_BUF - BUF_STEP);
        assertEq(beam.toc(), block.timestamp);
    }

    function testSetUnchanged() public {
        // No access to `psm` is required when there is nothing to change...
        vm.prank(pauseProxy);
        psm.deny(address(beam));

        // ...and the event is the only one emitted
        vm.expectEmit(true, true, true, true);
        emit Set(INITIAL_TIN, INITIAL_TOUT, INITIAL_BUF);
        vm.recordLogs();
        vm.prank(bud);
        beam.set(INITIAL_TIN, INITIAL_TOUT, INITIAL_BUF);
        assertEq(vm.getRecordedLogs().length, 1, "unexpected events");

        _assertPsm(INITIAL_TIN, INITIAL_TOUT, INITIAL_BUF);
        // ...but the cooldown still applies
        assertEq(beam.toc(), block.timestamp);
    }

    function testSetToBoundaries() public {
        vm.prank(pauseProxy);
        beam.file("tau", 0);

        // Walk up to `max`...
        for (uint256 tin = INITIAL_TIN; tin < TIN_MAX;) {
            tin += TIN_STEP;
            _set(TIN, tin);
        }
        assertEq(psm.tin(), TIN_MAX);
        _setReverts(TIN, TIN_MAX + 1, "DssLitePsmBeam/above-max");

        // ...and down to `min`
        for (uint256 tout = INITIAL_TOUT; tout > TOUT_MIN;) {
            tout = tout > TOUT_MIN + TOUT_STEP ? tout - TOUT_STEP : TOUT_MIN;
            _set(TOUT, tout);
        }
        assertEq(psm.tout(), TOUT_MIN);
        _setReverts(TOUT, TOUT_MIN - 1, "DssLitePsmBeam/below-min");
    }

    function testSetCooldown() public {
        uint256 t0 = block.timestamp;
        _set(TIN, INITIAL_TIN + TIN_STEP);
        assertEq(beam.toc(), t0);

        // The cooldown is shared by all params
        _setReverts(BUF, INITIAL_BUF + BUF_STEP, "DssLitePsmBeam/too-early");

        vm.warp(t0 + TAU - 1);
        _setReverts(BUF, INITIAL_BUF + BUF_STEP, "DssLitePsmBeam/too-early");

        vm.warp(t0 + TAU);
        _set(BUF, INITIAL_BUF + BUF_STEP);
        assertEq(beam.toc(), t0 + TAU);

        // Governance can either reset the cooldown...
        vm.prank(pauseProxy);
        beam.file("toc", 0);
        _set(TOUT, INITIAL_TOUT + TOUT_STEP);

        // ...or make it unreachable to disable the beam
        vm.prank(pauseProxy);
        beam.file("tau", type(uint64).max);
        skip(100 * 365 days);
        _setReverts(TOUT, INITIAL_TOUT, "DssLitePsmBeam/too-early");
    }

    function testSetRevertNotConfigured() public {
        // A brand new beam is inert, even with a facilitator and `psm` access
        DssLitePsmBeam b = new DssLitePsmBeam(address(psm));
        vm.prank(pauseProxy);
        psm.rely(address(b));
        b.kiss(bud);

        vm.startPrank(bud);
        vm.expectRevert("DssLitePsmBeam/param-not-configured");
        b.set(0, INITIAL_TOUT, INITIAL_BUF);
        vm.expectRevert("DssLitePsmBeam/param-not-configured");
        b.set(INITIAL_TIN, 0, INITIAL_BUF);
        vm.expectRevert("DssLitePsmBeam/param-not-configured");
        b.set(INITIAL_TIN, INITIAL_TOUT, 0);
        vm.stopPrank();

        // Governance can take a single param out of reach
        vm.prank(pauseProxy);
        beam.file(BUF, "step", 0);
        _setReverts(BUF, INITIAL_BUF + 1, "DssLitePsmBeam/param-not-configured");
        _set(TIN, INITIAL_TIN + TIN_STEP);
        _assertPsm(INITIAL_TIN + TIN_STEP, INITIAL_TOUT, INITIAL_BUF);
    }

    function testSetRevertOutOfBounds() public {
        vm.prank(pauseProxy);
        beam.file(TIN, "min", INITIAL_TIN);

        _setReverts(TIN, INITIAL_TIN - 1, "DssLitePsmBeam/below-min");
        _setReverts(TIN, TIN_MAX + 1, "DssLitePsmBeam/above-max");
        _setReverts(TOUT, TOUT_MIN - 1, "DssLitePsmBeam/below-min");
        _setReverts(TOUT, TOUT_MAX + 1, "DssLitePsmBeam/above-max");
        _setReverts(BUF, BUF_MIN - 1, "DssLitePsmBeam/below-min");
        _setReverts(BUF, BUF_MAX + 1, "DssLitePsmBeam/above-max");
    }

    function testSetRevertDeltaAboveStep() public {
        _setReverts(TIN, INITIAL_TIN + TIN_STEP + 1, "DssLitePsmBeam/delta-above-step");
        _setReverts(TOUT, INITIAL_TOUT + TOUT_STEP + 1, "DssLitePsmBeam/delta-above-step");
        _setReverts(BUF, INITIAL_BUF + BUF_STEP + 1, "DssLitePsmBeam/delta-above-step");
        _setReverts(BUF, INITIAL_BUF - BUF_STEP - 1, "DssLitePsmBeam/delta-above-step");
    }

    function testSetWhenCurrentValueIsOutOfBounds() public {
        // Governance sets values outside of the range the beam is allowed to work with
        uint256 tin = TIN_MAX + 10 * TIN_STEP;
        uint256 buf = BUF_MIN - 1;
        vm.prank(pauseProxy);
        psm.file("tin", tin);
        vm.prank(pauseProxy);
        psm.file("buf", buf);
        vm.prank(pauseProxy);
        beam.file("tau", 0);

        // The facilitator is not forced to bring them back into range
        _set(TOUT, INITIAL_TOUT + TOUT_STEP);
        _assertPsm(tin, INITIAL_TOUT + TOUT_STEP, buf);

        // The change is measured from the nearest bound
        _setReverts(TIN, TIN_MAX - TIN_STEP - 1, "DssLitePsmBeam/delta-above-step");
        _set(TIN, TIN_MAX - TIN_STEP);
        assertEq(psm.tin(), TIN_MAX - TIN_STEP);

        _setReverts(BUF, BUF_MIN + BUF_STEP + 1, "DssLitePsmBeam/delta-above-step");
        _set(BUF, BUF_MIN + BUF_STEP);
        assertEq(psm.buf(), BUF_MIN + BUF_STEP);
    }

    /*//////////////////////////////////
                   Halting
    //////////////////////////////////*/

    function testSetRevertHaltedSellGem() public {
        vm.prank(pauseProxy);
        mom.halt(address(psm), DssLitePsmMom.Flow.SELL);
        assertEq(psm.tin(), HALTED);

        // The beam cannot resume the halted flow, whatever the value
        _setReverts(TIN, TIN_MAX, "DssLitePsmBeam/halted");
        _setReverts(TIN, TIN_MIN, "DssLitePsmBeam/halted");
        _setReverts(TIN, INITIAL_TIN, "DssLitePsmBeam/halted");

        // The other params are still reachable, as long as `tin` is left as is
        vm.prank(bud);
        beam.set(HALTED, INITIAL_TOUT + TOUT_STEP, INITIAL_BUF + BUF_STEP);

        _assertPsm(HALTED, INITIAL_TOUT + TOUT_STEP, INITIAL_BUF + BUF_STEP);
    }

    function testSetRevertHaltedBuyGem() public {
        vm.prank(pauseProxy);
        mom.halt(address(psm), DssLitePsmMom.Flow.BUY);
        assertEq(psm.tout(), HALTED);

        _setReverts(TOUT, TOUT_MAX, "DssLitePsmBeam/halted");
        _setReverts(TOUT, TOUT_MIN, "DssLitePsmBeam/halted");
        _setReverts(TOUT, INITIAL_TOUT, "DssLitePsmBeam/halted");

        vm.prank(bud);
        beam.set(INITIAL_TIN + TIN_STEP, HALTED, INITIAL_BUF - BUF_STEP);

        _assertPsm(INITIAL_TIN + TIN_STEP, HALTED, INITIAL_BUF - BUF_STEP);
    }

    function testSetRevertHaltedBoth() public {
        vm.prank(pauseProxy);
        mom.halt(address(psm), DssLitePsmMom.Flow.BOTH);

        vm.startPrank(bud);
        vm.expectRevert("DssLitePsmBeam/halted");
        beam.set(INITIAL_TIN, INITIAL_TOUT, INITIAL_BUF);
        vm.expectRevert("DssLitePsmBeam/halted");
        beam.set(INITIAL_TIN, HALTED, INITIAL_BUF);
        vm.expectRevert("DssLitePsmBeam/halted");
        beam.set(HALTED, INITIAL_TOUT, INITIAL_BUF);

        beam.set(HALTED, HALTED, INITIAL_BUF + BUF_STEP);
        vm.stopPrank();
        _assertPsm(HALTED, HALTED, INITIAL_BUF + BUF_STEP);

        // Once governance resumes the flows, the beam can change the fees again
        vm.prank(pauseProxy);
        psm.file("tin", INITIAL_TIN);
        vm.prank(pauseProxy);
        psm.file("tout", INITIAL_TOUT);
        skip(TAU);
        vm.prank(bud);
        beam.set(INITIAL_TIN + TIN_STEP, INITIAL_TOUT + TOUT_STEP, INITIAL_BUF + BUF_STEP);
        _assertPsm(INITIAL_TIN + TIN_STEP, INITIAL_TOUT + TOUT_STEP, INITIAL_BUF + BUF_STEP);
    }

    function testSetCannotHalt() public {
        _setReverts(TIN, HALTED, "DssLitePsmBeam/above-max");
        _setReverts(TOUT, HALTED, "DssLitePsmBeam/above-max");

        // Not even with the loosest constraints the beam accepts
        vm.prank(pauseProxy);
        beam.file(TIN, "max", 1 ether);
        vm.prank(pauseProxy);
        beam.file(TIN, "step", 1 ether);
        vm.prank(pauseProxy);
        beam.file(TOUT, "max", 1 ether);
        vm.prank(pauseProxy);
        beam.file(TOUT, "step", 1 ether);

        _setReverts(TIN, HALTED, "DssLitePsmBeam/above-max");
        _setReverts(TOUT, HALTED, "DssLitePsmBeam/above-max");
    }

    /*//////////////////////////////////
                    Fuzz
    //////////////////////////////////*/

    function testFuzzSetFee(bool isTin, uint256 oldValue, uint256 newValue) public {
        bytes32 id = isTin ? TIN : TOUT;
        (uint256 min, uint256 max, uint256 step) = _cfgs(beam, id);
        oldValue = bound(oldValue, 0, 1 ether);
        newValue = bound(newValue, 0, 2 * max);
        vm.prank(pauseProxy);
        psm.file(id, oldValue);

        _checkSet(id, oldValue, newValue, min, max, step);
    }

    function testFuzzSetBuf(uint256 oldValue, uint256 newValue) public {
        (uint256 min, uint256 max, uint256 step) = beam.bufCfg();
        oldValue = bound(oldValue, 0, 2 * max);
        newValue = bound(newValue, 0, 2 * max);
        vm.prank(pauseProxy);
        psm.file("buf", oldValue);

        _checkSet(BUF, oldValue, newValue, min, max, step);
    }

    function testFuzzSetAll(uint256 tin, uint256 tout, uint256 buf) public {
        tin = bound(tin, 0, 2 * TIN_MAX);
        tout = bound(tout, 0, 2 * TOUT_MAX);
        buf = bound(buf, 0, 2 * BUF_MAX);
        bool ok = _isValid(INITIAL_TIN, tin, TIN_MIN, TIN_MAX, TIN_STEP)
            && _isValid(INITIAL_TOUT, tout, TOUT_MIN, TOUT_MAX, TOUT_STEP)
            && _isValid(INITIAL_BUF, buf, BUF_MIN, BUF_MAX, BUF_STEP);

        vm.prank(bud);
        try beam.set(tin, tout, buf) {
            assertTrue(ok, "set: should have reverted");
            _assertPsm(tin, tout, buf);
        } catch {
            assertFalse(ok, "set: should not have reverted");
            _assertPsm(INITIAL_TIN, INITIAL_TOUT, INITIAL_BUF);
        }
    }

    function _isValid(uint256 oldValue, uint256 newValue, uint256 min, uint256 max, uint256 step) internal pure returns (bool) {
        if (newValue == oldValue) return true;
        uint256 ref = oldValue < min ? min : oldValue > max ? max : oldValue;
        uint256 delta = newValue > ref ? newValue - ref : ref - newValue;
        return newValue >= min && newValue <= max && delta <= step;
    }

    function _checkSet(bytes32 id, uint256 oldValue, uint256 newValue, uint256 min, uint256 max, uint256 step) internal {
        bool ok = _isValid(oldValue, newValue, min, max, step);
        (uint256 tin, uint256 tout, uint256 buf) = _args(id, newValue);

        vm.prank(bud);
        try beam.set(tin, tout, buf) {
            assertTrue(ok, "set: should have reverted");
            assertEq(_read(id), newValue, "set: value not updated");
            assertEq(beam.toc(), block.timestamp, "set: toc not updated");
        } catch {
            assertFalse(ok, "set: should not have reverted");
            assertEq(_read(id), oldValue, "set: value changed on revert");
            assertEq(beam.toc(), 0, "set: toc changed on revert");
        }
    }

    function _read(bytes32 id) internal view returns (uint256) {
        return id == TIN ? psm.tin() : id == TOUT ? psm.tout() : psm.buf();
    }
}
