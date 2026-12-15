// SPDX-FileCopyrightText: © 2023 Dai Foundation <www.daifoundation.org>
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
import {PRE_MIGRATION_BLOCK} from "src/test/Fork.sol";
import {DssInstance, MCD} from "dss-test/MCD.sol";
import {DssLitePsmDeploy, DssLitePsmDeployParams, DssLitePsmInstance} from "./deployment/DssLitePsmDeploy.sol";
import {DssLitePsmInitConfig, DssLitePsmInit} from "./deployment/DssLitePsmInit.sol";
import {DssLitePsm} from "src/DssLitePsm.sol";
import {DssLitePsmMom} from "src/DssLitePsmMom.sol";

interface ProxyLike {
    function exec(address usr, bytes memory fax) external returns (bytes memory out);
}

interface ChiefLike {
    function hat() external view returns (address);
}

interface GemLike {
    function approve(address, uint256) external;
}

contract InitCaller {
    function init(DssInstance memory dss, DssLitePsmInstance memory inst, DssLitePsmInitConfig memory cfg) external {
        DssLitePsmInit.init(dss, inst, cfg);
    }
}

contract DssLitePsmMomTest is DssTest {
    address constant CHAINLOG = 0xdA0Ab1e0017DEbCd72Be8599041a2aa3bA7e740F;
    bytes32 constant ILK = "LITE-PSM-USDC-A";
    bytes32 constant PSM_MOM_KEY = "MCD_LITE_PSM_MOM";
    bytes32 constant PSM_KEY = "MCD_LITE_PSM_USDC_A";
    bytes32 constant POCKET_KEY = "MCD_POCKET_LITE_PSM_USDC_A";

    DssLitePsm litePsm;
    GemLike gem;
    address pocket;
    address pip;
    DssLitePsmMom mom;
    ProxyLike pauseProxy;
    address pause;
    DssInstance dss;
    ChiefLike chief;
    DssLitePsmInstance inst;
    DssLitePsmInitConfig cfg;
    InitCaller caller;

    function setUp() public {
        vm.createSelectFork("mainnet", PRE_MIGRATION_BLOCK);

        dss = MCD.loadFromChainlog(CHAINLOG);

        chief = ChiefLike(dss.chainlog.getAddress("MCD_ADM"));
        pauseProxy = ProxyLike(dss.chainlog.getAddress("MCD_PAUSE_PROXY"));
        pause = dss.chainlog.getAddress("MCD_PAUSE");
        gem = GemLike(dss.chainlog.getAddress("USDC"));
        pocket = makeAddr("Pocket");
        pip = dss.chainlog.getAddress("PIP_USDC");

        caller = new InitCaller();

        inst = DssLitePsmDeploy.deploy(
            DssLitePsmDeployParams({
                deployer: address(this),
                owner: address(pauseProxy),
                ilk: ILK,
                gem: address(gem),
                daiJoin: address(dss.daiJoin),
                pocket: pocket
            })
        );

        litePsm = DssLitePsm(inst.litePsm);
        mom = DssLitePsmMom(inst.mom);

        vm.prank(pocket);
        gem.approve(inst.litePsm, type(uint256).max);

        cfg = DssLitePsmInitConfig({
            psmKey: PSM_KEY,
            psmMomKey: PSM_MOM_KEY,
            pocketKey: POCKET_KEY,
            pip: pip,
            ilk: ILK,
            gem: address(gem),
            pocket: pocket
        });

        vm.label(CHAINLOG, "Chainlog");
        vm.label(address(pauseProxy), "PauseProxy");
        vm.label(address(dss.vat), "Vat");
        vm.label(address(dss.jug), "Jug");
        vm.label(address(dss.spotter), "Spotter");
        vm.label(address(dss.dai), "Dai");
        vm.label(address(dss.daiJoin), "DaiJoin");
        vm.label(inst.litePsm, "LitePsm");
        vm.label(inst.mom, "LitePsmMom");

        // Simulate a spell casting
        vm.prank(pause);
        pauseProxy.exec(address(caller), abi.encodeCall(caller.init, (dss, inst, cfg)));
    }

    function testSetOwner() public {
        vm.expectEmit(true, true, true, true);
        emit SetOwner(address(0x1234));
        vm.prank(address(pauseProxy));
        mom.setOwner(address(0x1234));
        assertEq(mom.owner(), address(0x1234));
    }

    function testSetOwnerNotAuthed() public {
        vm.expectRevert("DssLitePsmMom/not-owner");
        vm.prank(address(0x1337));
        mom.setOwner(address(0x1234));
    }

    function testSetAuthority() public {
        vm.expectEmit(true, true, true, true);
        emit SetAuthority(address(0x1234));
        vm.prank(address(pauseProxy));
        mom.setAuthority(address(0x1234));
        assertEq(mom.authority(), address(0x1234));
    }

    function testSetAuthorityNotAuthed() public {
        vm.expectRevert("DssLitePsmMom/not-owner");
        vm.prank(address(0x1337));
        mom.setAuthority(address(0x1234));
    }

    function doHalt(address sender, DssLitePsmMom.Flow what) internal {
        uint256 initial = vm.snapshot();

        vm.expectEmit(true, true, true, true);
        emit Halt(address(litePsm), what);

        vm.prank(sender);
        mom.halt(address(litePsm), what);

        if (what == DssLitePsmMom.Flow.SELL || what == DssLitePsmMom.Flow.BOTH) {
            assertEq(litePsm.tin(), litePsm.HALTED(), "doHalt: tin not set");
        }
        if (what == DssLitePsmMom.Flow.BUY || what == DssLitePsmMom.Flow.BOTH) {
            assertEq(litePsm.tout(), litePsm.HALTED(), "doHalt: tout not set");
        }

        vm.revertTo(initial);
    }

    function testHaltFromOwner() public {
        doHalt(address(pauseProxy), DssLitePsmMom.Flow.SELL);
        doHalt(address(pauseProxy), DssLitePsmMom.Flow.BUY);
        doHalt(address(pauseProxy), DssLitePsmMom.Flow.BOTH);
    }

    function testHaltFromHat() public {
        doHalt(address(chief.hat()), DssLitePsmMom.Flow.SELL);
        doHalt(address(chief.hat()), DssLitePsmMom.Flow.BUY);
        doHalt(address(chief.hat()), DssLitePsmMom.Flow.BOTH);
    }

    event SetOwner(address indexed _owner);
    event SetAuthority(address indexed _authority);
    event Halt(address indexed psm, DssLitePsmMom.Flow indexed what);
}
