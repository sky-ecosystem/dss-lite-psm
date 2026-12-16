// DssLitePsmBeam.spec

using DssLitePsm as psm;

methods {
    function wards(address) external returns (uint256) envfree;
    function buds(address) external returns (uint256) envfree;
    function tinCfg() external returns (uint256, uint256, uint256) envfree;
    function toutCfg() external returns (uint256, uint256, uint256) envfree;
    function bufCfg() external returns (uint256, uint256, uint256) envfree;
    function tau() external returns (uint64) envfree;
    function toc() external returns (uint128) envfree;
    function HALTED() external returns (uint256) envfree;
    function psm.wards(address) external returns (uint256) envfree;
    function psm.bud(address) external returns (uint256) envfree;
    function psm.vow() external returns (address) envfree;
    function psm.tin() external returns (uint256) envfree;
    function psm.tout() external returns (uint256) envfree;
    function psm.buf() external returns (uint256) envfree;
    function psm.HALTED() external returns (uint256) envfree;
}

definition WAD() returns mathint = 10^18;
definition TIN() returns bytes32 = to_bytes32(0x74696e0000000000000000000000000000000000000000000000000000000000); // "tin"
definition TOUT() returns bytes32 = to_bytes32(0x746f757400000000000000000000000000000000000000000000000000000000); // "tout"
definition BUF() returns bytes32 = to_bytes32(0x6275660000000000000000000000000000000000000000000000000000000000); // "buf"
definition MIN() returns bytes32 = to_bytes32(0x6d696e0000000000000000000000000000000000000000000000000000000000); // "min"
definition MAX() returns bytes32 = to_bytes32(0x6d61780000000000000000000000000000000000000000000000000000000000); // "max"
definition STEP() returns bytes32 = to_bytes32(0x7374657000000000000000000000000000000000000000000000000000000000); // "step"
definition TAU() returns bytes32 = to_bytes32(0x7461750000000000000000000000000000000000000000000000000000000000); // "tau"
definition TOC() returns bytes32 = to_bytes32(0x746f630000000000000000000000000000000000000000000000000000000000); // "toc"
// The value a change is measured from: the current one, or the nearest bound if it lies outside [lo, hi]
definition clamp(mathint x, mathint lo, mathint hi) returns mathint = x < lo ? lo : (x > hi ? hi : x);
definition absDiff(mathint x, mathint y) returns mathint = x > y ? x - y : y - x;

// Every external interaction issued by the beam itself, recorded at the opcode level
persistent ghost mapping(address => bool) calledTarget;
persistent ghost mathint valueCalls;
persistent ghost mathint forbiddenCalls;

hook CALL(uint g, address addr, uint value, uint argsOffset, uint argsLength, uint retOffset, uint retLength) uint rc {
    if (executingContract == currentContract) {
        calledTarget[addr] = true;
        if (value > 0) {
            valueCalls = valueCalls + 1;
        }
    }
}

hook STATICCALL(uint g, address addr, uint argsOffset, uint argsLength, uint retOffset, uint retLength) uint rc {
    if (executingContract == currentContract) {
        calledTarget[addr] = true;
    }
}

hook DELEGATECALL(uint g, address addr, uint argsOffset, uint argsLength, uint retOffset, uint retLength) uint rc {
    if (executingContract == currentContract) {
        forbiddenCalls = forbiddenCalls + 1;
    }
}

hook CALLCODE(uint g, address addr, uint value, uint argsOffset, uint argsLength, uint retOffset, uint retLength) uint rc {
    if (executingContract == currentContract) {
        forbiddenCalls = forbiddenCalls + 1;
    }
}

hook CREATE1(uint value, uint offset, uint length) address v {
    if (executingContract == currentContract) {
        forbiddenCalls = forbiddenCalls + 1;
    }
}

hook CREATE2(uint value, uint offset, uint length, bytes32 salt) address v {
    if (executingContract == currentContract) {
        forbiddenCalls = forbiddenCalls + 1;
    }
}

// Verify that min can never be greater than max for any of the psm parameters
invariant tinMin_LessOrEqual_tinMax() currentContract.tinCfg.min <= currentContract.tinCfg.max;
invariant toutMin_LessOrEqual_toutMax() currentContract.toutCfg.min <= currentContract.toutCfg.max;
invariant bufMin_LessOrEqual_bufMax() currentContract.bufCfg.min <= currentContract.bufCfg.max;

// Verify that the constraints for the fees can never exceed 100%, which keeps HALTED out of reach
invariant tinCfg_LessOrEqual_WAD() to_mathint(currentContract.tinCfg.min) <= WAD() &&
                                   to_mathint(currentContract.tinCfg.max) <= WAD() &&
                                   to_mathint(currentContract.tinCfg.step) <= WAD();
invariant toutCfg_LessOrEqual_WAD() to_mathint(currentContract.toutCfg.min) <= WAD() &&
                                    to_mathint(currentContract.toutCfg.max) <= WAD() &&
                                    to_mathint(currentContract.toutCfg.step) <= WAD();

// Verify no more entry points exist
rule entryPoints(method f) filtered { f -> f.contract == currentContract && !f.isView } {
    env e;

    calldataarg args;
    f(e, args);

    assert f.selector == sig:rely(address).selector ||
           f.selector == sig:deny(address).selector ||
           f.selector == sig:kiss(address).selector ||
           f.selector == sig:diss(address).selector ||
           f.selector == sig:file(bytes32, uint256).selector ||
           f.selector == sig:file(bytes32, bytes32, uint256).selector ||
           f.selector == sig:set(uint256, uint256, uint256).selector, "unexpected entry point";
}

// Verify that each storage layout is only modified in the corresponding functions
rule storageAffected(method f) filtered { f -> f.contract == currentContract } {
    env e;

    address anyAddr;

    mathint wardsBefore = wards(anyAddr);
    mathint budsBefore = buds(anyAddr);
    mathint tinMinBefore; mathint tinMaxBefore; mathint tinStepBefore;
    tinMinBefore, tinMaxBefore, tinStepBefore = tinCfg();
    mathint toutMinBefore; mathint toutMaxBefore; mathint toutStepBefore;
    toutMinBefore, toutMaxBefore, toutStepBefore = toutCfg();
    mathint bufMinBefore; mathint bufMaxBefore; mathint bufStepBefore;
    bufMinBefore, bufMaxBefore, bufStepBefore = bufCfg();
    mathint tauBefore = tau();
    mathint tocBefore = toc();

    calldataarg args;
    f(e, args);

    mathint wardsAfter = wards(anyAddr);
    mathint budsAfter = buds(anyAddr);
    mathint tinMinAfter; mathint tinMaxAfter; mathint tinStepAfter;
    tinMinAfter, tinMaxAfter, tinStepAfter = tinCfg();
    mathint toutMinAfter; mathint toutMaxAfter; mathint toutStepAfter;
    toutMinAfter, toutMaxAfter, toutStepAfter = toutCfg();
    mathint bufMinAfter; mathint bufMaxAfter; mathint bufStepAfter;
    bufMinAfter, bufMaxAfter, bufStepAfter = bufCfg();
    mathint tauAfter = tau();
    mathint tocAfter = toc();

    assert wardsAfter != wardsBefore => f.selector == sig:rely(address).selector || f.selector == sig:deny(address).selector, "wards[x] changed in an unexpected function";
    assert budsAfter != budsBefore => f.selector == sig:kiss(address).selector || f.selector == sig:diss(address).selector, "buds[x] changed in an unexpected function";
    assert tinMinAfter != tinMinBefore => f.selector == sig:file(bytes32, bytes32, uint256).selector, "tinCfg.min changed in an unexpected function";
    assert tinMaxAfter != tinMaxBefore => f.selector == sig:file(bytes32, bytes32, uint256).selector, "tinCfg.max changed in an unexpected function";
    assert tinStepAfter != tinStepBefore => f.selector == sig:file(bytes32, bytes32, uint256).selector, "tinCfg.step changed in an unexpected function";
    assert toutMinAfter != toutMinBefore => f.selector == sig:file(bytes32, bytes32, uint256).selector, "toutCfg.min changed in an unexpected function";
    assert toutMaxAfter != toutMaxBefore => f.selector == sig:file(bytes32, bytes32, uint256).selector, "toutCfg.max changed in an unexpected function";
    assert toutStepAfter != toutStepBefore => f.selector == sig:file(bytes32, bytes32, uint256).selector, "toutCfg.step changed in an unexpected function";
    assert bufMinAfter != bufMinBefore => f.selector == sig:file(bytes32, bytes32, uint256).selector, "bufCfg.min changed in an unexpected function";
    assert bufMaxAfter != bufMaxBefore => f.selector == sig:file(bytes32, bytes32, uint256).selector, "bufCfg.max changed in an unexpected function";
    assert bufStepAfter != bufStepBefore => f.selector == sig:file(bytes32, bytes32, uint256).selector, "bufCfg.step changed in an unexpected function";
    assert tauAfter != tauBefore => f.selector == sig:file(bytes32, uint256).selector, "tau changed in an unexpected function";
    assert tocAfter != tocBefore => f.selector == sig:file(bytes32, uint256).selector || f.selector == sig:set(uint256, uint256, uint256).selector, "toc changed in an unexpected function";
}

// Verify that psm storage is only modified by the facilitators through set, and only for tin, tout and buf
rule psmStorageAffected(method f) filtered { f -> f.contract == currentContract } {
    env e;

    address anyAddr;

    mathint budsSender = buds(e.msg.sender);

    mathint psmWardsBefore = psm.wards(anyAddr);
    mathint psmBudBefore = psm.bud(anyAddr);
    address psmVowBefore = psm.vow();
    mathint psmTinBefore = psm.tin();
    mathint psmToutBefore = psm.tout();
    mathint psmBufBefore = psm.buf();

    calldataarg args;
    f(e, args);

    mathint psmWardsAfter = psm.wards(anyAddr);
    mathint psmBudAfter = psm.bud(anyAddr);
    address psmVowAfter = psm.vow();
    mathint psmTinAfter = psm.tin();
    mathint psmToutAfter = psm.tout();
    mathint psmBufAfter = psm.buf();

    assert psmWardsAfter == psmWardsBefore, "psm.wards[x] changed";
    assert psmBudAfter == psmBudBefore, "psm.bud[x] changed";
    assert psmVowAfter == psmVowBefore, "psm.vow changed";
    assert psmTinAfter != psmTinBefore => f.selector == sig:set(uint256, uint256, uint256).selector && budsSender == 1, "psm.tin changed in an unexpected function or by an unexpected sender";
    assert psmToutAfter != psmToutBefore => f.selector == sig:set(uint256, uint256, uint256).selector && budsSender == 1, "psm.tout changed in an unexpected function or by an unexpected sender";
    assert psmBufAfter != psmBufBefore => f.selector == sig:set(uint256, uint256, uint256).selector && budsSender == 1, "psm.buf changed in an unexpected function or by an unexpected sender";
}

// Verify that the beam can neither halt swaps in psm nor resume them
rule haltedUnaffected(method f) filtered { f -> f.contract == currentContract } {
    env e;

    requireInvariant tinCfg_LessOrEqual_WAD();
    requireInvariant toutCfg_LessOrEqual_WAD();
    // Happening in the constructor
    require HALTED() == psm.HALTED();

    bool tinHaltedBefore = psm.tin() == psm.HALTED();
    bool toutHaltedBefore = psm.tout() == psm.HALTED();

    calldataarg args;
    f(e, args);

    bool tinHaltedAfter = psm.tin() == psm.HALTED();
    bool toutHaltedAfter = psm.tout() == psm.HALTED();

    assert tinHaltedAfter <=> tinHaltedBefore, "selling gems was either halted or resumed";
    assert toutHaltedAfter <=> toutHaltedBefore, "buying gems was either halted or resumed";
}

// Verify that the beam only ever calls psm, with no value, and never delegates or deploys
rule externalCalls(method f) filtered { f -> f.contract == currentContract } {
    env e;

    require forall address a. !calledTarget[a];
    require valueCalls == 0;
    require forbiddenCalls == 0;

    calldataarg args;
    f(e, args);

    assert forall address a. calledTarget[a] => a == psm, "a contract other than psm was called";
    assert valueCalls == 0, "a call carried value";
    assert forbiddenCalls == 0, "a delegatecall, callcode or create was issued";
}

// Verify correct storage changes for non reverting rely
rule rely(address usr) {
    env e;

    address otherAddr;
    require otherAddr != usr;

    mathint wardsOtherBefore = wards(otherAddr);

    rely(e, usr);

    mathint wardsUsrAfter = wards(usr);
    mathint wardsOtherAfter = wards(otherAddr);

    assert wardsUsrAfter == 1, "rely did not set wards[usr]";
    assert wardsOtherAfter == wardsOtherBefore, "rely did not keep unchanged the rest of wards[x]";
}

// Verify revert rules on rely
rule rely_revert(address usr) {
    env e;

    mathint wardsSender = wards(e.msg.sender);

    rely@withrevert(e, usr);

    bool revert1 = e.msg.value > 0;
    bool revert2 = wardsSender != 1;

    assert lastReverted <=> revert1 || revert2, "Revert rules failed";
}

// Verify correct storage changes for non reverting deny
rule deny(address usr) {
    env e;

    address otherAddr;
    require otherAddr != usr;

    mathint wardsOtherBefore = wards(otherAddr);

    deny(e, usr);

    mathint wardsUsrAfter = wards(usr);
    mathint wardsOtherAfter = wards(otherAddr);

    assert wardsUsrAfter == 0, "deny did not set wards[usr]";
    assert wardsOtherAfter == wardsOtherBefore, "deny did not keep unchanged the rest of wards[x]";
}

// Verify revert rules on deny
rule deny_revert(address usr) {
    env e;

    mathint wardsSender = wards(e.msg.sender);

    deny@withrevert(e, usr);

    bool revert1 = e.msg.value > 0;
    bool revert2 = wardsSender != 1;

    assert lastReverted <=> revert1 || revert2, "Revert rules failed";
}

// Verify correct storage changes for non reverting kiss
rule kiss(address usr) {
    env e;

    address otherAddr;
    require otherAddr != usr;

    mathint budsOtherBefore = buds(otherAddr);

    kiss(e, usr);

    mathint budsUsrAfter = buds(usr);
    mathint budsOtherAfter = buds(otherAddr);

    assert budsUsrAfter == 1, "kiss did not set buds[usr]";
    assert budsOtherAfter == budsOtherBefore, "kiss did not keep unchanged the rest of buds[x]";
}

// Verify revert rules on kiss
rule kiss_revert(address usr) {
    env e;

    mathint wardsSender = wards(e.msg.sender);

    kiss@withrevert(e, usr);

    bool revert1 = e.msg.value > 0;
    bool revert2 = wardsSender != 1;

    assert lastReverted <=> revert1 || revert2, "Revert rules failed";
}

// Verify correct storage changes for non reverting diss
rule diss(address usr) {
    env e;

    address otherAddr;
    require otherAddr != usr;

    mathint budsOtherBefore = buds(otherAddr);

    diss(e, usr);

    mathint budsUsrAfter = buds(usr);
    mathint budsOtherAfter = buds(otherAddr);

    assert budsUsrAfter == 0, "diss did not set buds[usr]";
    assert budsOtherAfter == budsOtherBefore, "diss did not keep unchanged the rest of buds[x]";
}

// Verify revert rules on diss
rule diss_revert(address usr) {
    env e;

    mathint wardsSender = wards(e.msg.sender);

    diss@withrevert(e, usr);

    bool revert1 = e.msg.value > 0;
    bool revert2 = wardsSender != 1;

    assert lastReverted <=> revert1 || revert2, "Revert rules failed";
}

// Verify correct storage changes for non reverting file
rule file_uint256(bytes32 what, uint256 data) {
    env e;

    mathint tauBefore = tau();
    mathint tocBefore = toc();

    file(e, what, data);

    mathint tauAfter = tau();
    mathint tocAfter = toc();

    assert what == TAU() => tauAfter == to_mathint(data), "file did not set tau";
    assert what != TAU() => tauAfter == tauBefore, "file did not keep unchanged tau";
    assert what == TOC() => tocAfter == to_mathint(data), "file did not set toc";
    assert what != TOC() => tocAfter == tocBefore, "file did not keep unchanged toc";
}

// Verify revert rules on file
rule file_uint256_revert(bytes32 what, uint256 data) {
    env e;

    mathint wardsSender = wards(e.msg.sender);

    file@withrevert(e, what, data);

    bool revert1 = e.msg.value > 0;
    bool revert2 = wardsSender != 1;
    bool revert3 = what != TAU() && what != TOC();
    bool revert4 = what == TAU() && to_mathint(data) > max_uint64;
    bool revert5 = what == TOC() && to_mathint(data) > max_uint128;

    assert lastReverted <=> revert1 || revert2 || revert3 ||
                            revert4 || revert5, "Revert rules failed";
}

// Verify correct storage changes for non reverting file
rule file_id_uint256(bytes32 id, bytes32 what, uint256 data) {
    env e;

    mathint tinMinBefore; mathint tinMaxBefore; mathint tinStepBefore;
    tinMinBefore, tinMaxBefore, tinStepBefore = tinCfg();
    mathint toutMinBefore; mathint toutMaxBefore; mathint toutStepBefore;
    toutMinBefore, toutMaxBefore, toutStepBefore = toutCfg();
    mathint bufMinBefore; mathint bufMaxBefore; mathint bufStepBefore;
    bufMinBefore, bufMaxBefore, bufStepBefore = bufCfg();

    file(e, id, what, data);

    mathint tinMinAfter; mathint tinMaxAfter; mathint tinStepAfter;
    tinMinAfter, tinMaxAfter, tinStepAfter = tinCfg();
    mathint toutMinAfter; mathint toutMaxAfter; mathint toutStepAfter;
    toutMinAfter, toutMaxAfter, toutStepAfter = toutCfg();
    mathint bufMinAfter; mathint bufMaxAfter; mathint bufStepAfter;
    bufMinAfter, bufMaxAfter, bufStepAfter = bufCfg();

    assert id == TIN() && what == MIN() => tinMinAfter == to_mathint(data), "file did not set tinCfg.min";
    assert id != TIN() || what != MIN() => tinMinAfter == tinMinBefore, "file did not keep unchanged tinCfg.min";
    assert id == TIN() && what == MAX() => tinMaxAfter == to_mathint(data), "file did not set tinCfg.max";
    assert id != TIN() || what != MAX() => tinMaxAfter == tinMaxBefore, "file did not keep unchanged tinCfg.max";
    assert id == TIN() && what == STEP() => tinStepAfter == to_mathint(data), "file did not set tinCfg.step";
    assert id != TIN() || what != STEP() => tinStepAfter == tinStepBefore, "file did not keep unchanged tinCfg.step";
    assert id == TOUT() && what == MIN() => toutMinAfter == to_mathint(data), "file did not set toutCfg.min";
    assert id != TOUT() || what != MIN() => toutMinAfter == toutMinBefore, "file did not keep unchanged toutCfg.min";
    assert id == TOUT() && what == MAX() => toutMaxAfter == to_mathint(data), "file did not set toutCfg.max";
    assert id != TOUT() || what != MAX() => toutMaxAfter == toutMaxBefore, "file did not keep unchanged toutCfg.max";
    assert id == TOUT() && what == STEP() => toutStepAfter == to_mathint(data), "file did not set toutCfg.step";
    assert id != TOUT() || what != STEP() => toutStepAfter == toutStepBefore, "file did not keep unchanged toutCfg.step";
    assert id == BUF() && what == MIN() => bufMinAfter == to_mathint(data), "file did not set bufCfg.min";
    assert id != BUF() || what != MIN() => bufMinAfter == bufMinBefore, "file did not keep unchanged bufCfg.min";
    assert id == BUF() && what == MAX() => bufMaxAfter == to_mathint(data), "file did not set bufCfg.max";
    assert id != BUF() || what != MAX() => bufMaxAfter == bufMaxBefore, "file did not keep unchanged bufCfg.max";
    assert id == BUF() && what == STEP() => bufStepAfter == to_mathint(data), "file did not set bufCfg.step";
    assert id != BUF() || what != STEP() => bufStepAfter == bufStepBefore, "file did not keep unchanged bufCfg.step";
}

// Verify revert rules on file
rule file_id_uint256_revert(bytes32 id, bytes32 what, uint256 data) {
    env e;

    mathint wardsSender = wards(e.msg.sender);
    mathint tinMin; mathint tinMax; mathint a;
    tinMin, tinMax, a = tinCfg();
    mathint toutMin; mathint toutMax;
    toutMin, toutMax, a = toutCfg();
    mathint bufMin; mathint bufMax;
    bufMin, bufMax, a = bufCfg();

    file@withrevert(e, id, what, data);

    bool revert1  = e.msg.value > 0;
    bool revert2  = wardsSender != 1;
    bool revert3  = id != TIN() && id != TOUT() && id != BUF();
    bool revert4  = (id == TIN() || id == TOUT()) && to_mathint(data) > WAD();
    bool revert5  = what != MIN() && what != MAX() && what != STEP();
    bool revert6  = id == TIN() && what == MIN() && to_mathint(data) > tinMax;
    bool revert7  = id == TIN() && what == MAX() && to_mathint(data) < tinMin;
    bool revert8  = id == TOUT() && what == MIN() && to_mathint(data) > toutMax;
    bool revert9  = id == TOUT() && what == MAX() && to_mathint(data) < toutMin;
    bool revert10 = id == BUF() && what == MIN() && to_mathint(data) > bufMax;
    bool revert11 = id == BUF() && what == MAX() && to_mathint(data) < bufMin;

    assert lastReverted <=> revert1  || revert2  || revert3  ||
                            revert4  || revert5  || revert6  ||
                            revert7  || revert8  || revert9  ||
                            revert10 || revert11, "Revert rules failed";
}

// Verify correct storage changes for non reverting set
rule set(uint256 tin, uint256 tout, uint256 buf) {
    env e;

    // Practical assumption, as toc is a uint128
    require e.block.timestamp <= max_uint128;

    mathint halted = HALTED();
    mathint tinMin; mathint tinMax; mathint tinStep;
    tinMin, tinMax, tinStep = tinCfg();
    mathint toutMin; mathint toutMax; mathint toutStep;
    toutMin, toutMax, toutStep = toutCfg();
    mathint bufMin; mathint bufMax; mathint bufStep;
    bufMin, bufMax, bufStep = bufCfg();

    mathint psmTinBefore = psm.tin();
    mathint psmToutBefore = psm.tout();
    mathint psmBufBefore = psm.buf();

    set(e, tin, tout, buf);

    mathint tocAfter = toc();
    mathint psmTinAfter = psm.tin();
    mathint psmToutAfter = psm.tout();
    mathint psmBufAfter = psm.buf();

    assert tocAfter == to_mathint(e.block.timestamp), "set did not set toc to the current timestamp";
    assert psmTinAfter == to_mathint(tin), "set did not leave psm.tin as tin";
    assert psmToutAfter == to_mathint(tout), "set did not leave psm.tout as tout";
    assert psmBufAfter == to_mathint(buf), "set did not leave psm.buf as buf";
    // A value can only change when its parameter is configured and not halted, to a value within the
    // bounds and no further than a step away
    assert psmTinAfter != psmTinBefore => psmTinBefore != halted, "set changed psm.tin while halted";
    assert psmTinAfter != psmTinBefore => tinStep > 0, "set changed psm.tin while not configured";
    assert psmTinAfter != psmTinBefore => psmTinAfter >= tinMin && psmTinAfter <= tinMax, "set did not keep psm.tin within the bounds";
    assert psmTinAfter != psmTinBefore => absDiff(psmTinAfter, clamp(psmTinBefore, tinMin, tinMax)) <= tinStep, "set changed psm.tin by more than a step";
    assert psmToutAfter != psmToutBefore => psmToutBefore != halted, "set changed psm.tout while halted";
    assert psmToutAfter != psmToutBefore => toutStep > 0, "set changed psm.tout while not configured";
    assert psmToutAfter != psmToutBefore => psmToutAfter >= toutMin && psmToutAfter <= toutMax, "set did not keep psm.tout within the bounds";
    assert psmToutAfter != psmToutBefore => absDiff(psmToutAfter, clamp(psmToutBefore, toutMin, toutMax)) <= toutStep, "set changed psm.tout by more than a step";
    assert psmBufAfter != psmBufBefore => bufStep > 0, "set changed psm.buf while not configured";
    assert psmBufAfter != psmBufBefore => psmBufAfter >= bufMin && psmBufAfter <= bufMax, "set did not keep psm.buf within the bounds";
    assert psmBufAfter != psmBufBefore => absDiff(psmBufAfter, clamp(psmBufBefore, bufMin, bufMax)) <= bufStep, "set changed psm.buf by more than a step";
}

// Verify revert rules on set
rule set_revert(uint256 tin, uint256 tout, uint256 buf) {
    env e;

    // Keeps psm.file from reverting for a fee out of range
    requireInvariant tinCfg_LessOrEqual_WAD();
    requireInvariant toutCfg_LessOrEqual_WAD();

    require psm.wards(currentContract) == 1;

    mathint budsSender = buds(e.msg.sender);
    mathint tau = tau();
    mathint toc = toc();
    mathint halted = HALTED();
    mathint tinMin; mathint tinMax; mathint tinStep;
    tinMin, tinMax, tinStep = tinCfg();
    mathint toutMin; mathint toutMax; mathint toutStep;
    toutMin, toutMax, toutStep = toutCfg();
    mathint bufMin; mathint bufMax; mathint bufStep;
    bufMin, bufMax, bufStep = bufCfg();

    mathint psmTin = psm.tin();
    mathint psmTout = psm.tout();
    mathint psmBuf = psm.buf();

    // A value equal to the current one is left untouched and is not checked at all
    bool tinChanged = to_mathint(tin) != psmTin;
    bool toutChanged = to_mathint(tout) != psmTout;
    bool bufChanged = to_mathint(buf) != psmBuf;

    set@withrevert(e, tin, tout, buf);

    bool revert1  = e.msg.value > 0;
    bool revert2  = budsSender != 1;
    bool revert3  = tau + toc > max_uint128;
    bool revert4  = to_mathint(e.block.timestamp) < tau + toc;
    bool revert5  = tinChanged && psmTin == halted;
    bool revert6  = tinChanged && tinStep == 0;
    bool revert7  = tinChanged && to_mathint(tin) < tinMin;
    bool revert8  = tinChanged && to_mathint(tin) > tinMax;
    bool revert9  = tinChanged && absDiff(tin, clamp(psmTin, tinMin, tinMax)) > tinStep;
    bool revert10 = toutChanged && psmTout == halted;
    bool revert11 = toutChanged && toutStep == 0;
    bool revert12 = toutChanged && to_mathint(tout) < toutMin;
    bool revert13 = toutChanged && to_mathint(tout) > toutMax;
    bool revert14 = toutChanged && absDiff(tout, clamp(psmTout, toutMin, toutMax)) > toutStep;
    bool revert15 = bufChanged && bufStep == 0;
    bool revert16 = bufChanged && to_mathint(buf) < bufMin;
    bool revert17 = bufChanged && to_mathint(buf) > bufMax;
    bool revert18 = bufChanged && absDiff(buf, clamp(psmBuf, bufMin, bufMax)) > bufStep;

    assert lastReverted <=> revert1  || revert2  || revert3  ||
                            revert4  || revert5  || revert6  ||
                            revert7  || revert8  || revert9  ||
                            revert10 || revert11 || revert12 ||
                            revert13 || revert14 || revert15 ||
                            revert16 || revert17 || revert18, "Revert rules failed";
}
