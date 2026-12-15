# `dss-lite-psm`

Lightweight Peg Stability Module (LitePSM) implementation.

## Table of Contents

<!-- vim-markdown-toc GFM -->

- [Deployments](#deployments)
- [Overview](#overview)
- [Architecture](#architecture)
  - [Design and Constraints](#design-and-constraints)
  - [Known Limitations](#known-limitations)
    - [1. Potential Front-Running](#1-potential-front-running)
    - [2. No Slippage Protection](#2-no-slippage-protection)
    - [3. No Support for Upgradeable Gems](#3-no-support-for-upgradeable-gems)
    - [4. Emergency Shutdown](#4-emergency-shutdown)
- [Bounded External Access (`DssLitePsmBeam`)](#bounded-external-access-dsslitepsmbeam)
  - [Boundaries](#boundaries)
  - [Halted Flows](#halted-flows)
  - [Disabling the Beam](#disabling-the-beam)
- [Contributing](#contributing)

<!-- vim-markdown-toc -->

## Deployments

| Network          | Chain ID | Description  | Address                                                                                                               |
| :------          | -------: | :----------  | :------                                                                                                               |
| Ethereum Mainnet | 1        | Gem (USDC)   | [`0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48`][usdc] |
|                  |          | Lite PSM     | [`0xf6e72Db5454dd049d0788e411b06CfAF16853042`][lite-psm]                                                              |
|                  |          | Pocket       | [`0x37305B1cD40574E4C5Ce33f8e8306Be057fD7341`][pocket]                                                                |
|                  |          | Lite PSM Mom | [`0x467b32b0407Ad764f56304420Cddaa563bDab425`][lite-psm-mom]                                                          |

  [usdc]: https://etherscan.io/address/0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48
  [lite-psm]: https://etherscan.io/address/0xf6e72Db5454dd049d0788e411b06CfAF16853042
  [pocket]: https://etherscan.io/address/0x37305B1cD40574E4C5Ce33f8e8306Be057fD7341
  [lite-psm-mom]: https://etherscan.io/address/0x467b32b0407Ad764f56304420Cddaa563bDab425

## Overview

A Peg Stability Module (PSM) is a facility through which users can freely swap Dai for stablecoins with no slippage.
MakerDAO Governance can enable swap fees, though, which are computed as revenue for the protocol.

This module is heavily inspired by the [current PSM][psm], [PSM v2][psm-v2] and some other PSM prototypes within
MakerDAO repositories.

The issue with those implementations is that swapping through them can be quite gas intensive, because they manipulate
the `Vat` (MakerDAO's main accounting module) directly on every swap.

To help alleviate this problem, `DssLitePsm` aims to be more gas efficient. The strategy is to allow users to swap in a
**pool** of pre-minted Dai and stablecoins, reducing the swap to 2 ERC-20 token transfers with little overhead.

The required bookkeeping is done _off-band_ (not to be confused with _off-chain_), through a set of permissionless
functions that aim to keep the pool operating under the predefined constraints, and incorporate the accumulated swap
fees into the protocol's surplus buffer.

Furthermore, there is a new requirement &ndash; related to MakerDAO Endgame &ndash; to allow authorized parties to swap
through the PSM without paying any fees, even if they have been activated by Governance. Apart from the existing
permissionless `buyGem` / `sellGem` functions, this iteration introduces `buyGemNoFee` / `sellGemNoFee` permissioned
counterparties.

Last, but not least, in this version `gem` balance **can** be held in a different address to allow the protocol to
receive yield from stablecoins that require the custody of the assets to be segregated. This address can be either an
orphaned EOA or a bespoke smart contract. The only constraint is that `DssLitePsm` **should** be able to freely move any
amount of `gem` on behalf of such address.

## Architecture

A simplified diagram of the `DssLitePsm` architecture:

```
                                                buyGemNoFee /
                                           ╭────────────────────────  🤴
 ╭─────────╮                               │    sellGemNoFee      Whitelisted
 │         │       transferFrom            │                         User
 │   Gem   ◄────────────────────────────╮  │
 │         │                            │  │
 ╰────▲────╯                            │  │
      │                                 │  │
      │                                 │  │
      │ approve ·····╮                  │  │
      │              ╎                  │  │
╭─────┴────╮         ╎          ╭───────┴──▼───╮
│          │         ╎          │              │     buyGem /
│  Pocket  │         ╰·········>│  DssLitePsm  ◄────────────────────  🧑
│          │                    │              │     sellGem         User
╰──────────╯                    ╰─┬──┬──┬──▲─▲─╯
                                  │  │  │  │ │
                                  │  │  │  │ │
                 frob             │  │  │  │ │
     ╭────────────────────────────╯  │  │  │ │
     │                               │  │  │ │
     │                               │  │  │ │
     │                               │  │  │ │ fill / trim / chug
     │                   join / exit │  │  │ ╰──────────────────────  👷
     │                               │  │  │                        Keeper
     │                               │  │  │
╭────▼────╮          ╭───────────╮   │  │  │           ╭─────────────────╮   
│         │   move   │           │   │  │  │   file    │                 │   
│   Vat   ◄──────────┤  DaiJoin  ◄───╯  │  ╰───────────│  DssLitePsmMom  │   
│         │          │           │      │              │                 │   
╰─────────╯          ╰─────┬─────╯      │              ╰─────────────────╯   
                           │            │
                           │            │
               mint / burn │            │
                           │            │ transfer / transferFrom
                           │            │
                      ╭────▼────╮       │
                      │         │       │
                      │   Dai   ◄───────╯
                      │         │
                      ╰─────────╯
```

### Design and Constraints

These are the main constraints that guided the design of this module:

1. Gas efficiency: make swaps as cheap in terms of gas as possible, without sacrificing security and readability.
1. Backwards compatibility: the new implementation should not break integrations with the current one.
1. Permissioned no-fee swaps: specific actors are allowed to use the PSM for swaps without paying any swap fees.

Part of the Dai liquidity available in `DssLitePsm` is technically unbacked Dai. This not a problem because the Dai is
locked into `DssLitePsm` until users deposit USDC, backing the amount that is going to be released.

### Known Limitations

#### 1. Potential Front-Running

`DssLitePsm` relies on pre-minted Dai. It is designed to keep a fixed-sized amount (`buf`) of it available most of the
time.  However, when users call `buyGem`, the amount of Dai available will be temporarily larger than `buf`.

**Scenario A:** a user might observe the outstanding amount of Dai and wish to call `sellGem` to receive the total of
Dai in return. In that scenario, there is a possibility of a transaction calling any of the permissionless bookkeeping
functions to front-run them, causing the swap to fail, as the Dai liquidity would be lower than the required amount.

The scenario A above is not possible with the current PSM implementation because each swap is "self-balancing", so no
off-band bookkeeping is required.

**Scenario B:** a large swap might front-run another one, even if unintentionally. Imagine there is `10M` Dai
outstanding in `DssLitePsm`. If Alice &ndash; who wants to swap `8M` &ndash; and Bob &ndash; who wants to swap `3M`
&ndash; submit their transactions at the same time, only the first one will be executed.

The scenario B above is not possible with the current PSM implementation because `sellGem` is able to mint Dai
on-the-fly to fulfill the swap, given that there is enough room in the debt ceiling.

Notice how the same issue happens in `buyGem`, however the amount of `gem` deposited into `DssLitePsm` is only bounded
by the debt ceiling, while the amount of `Dai` will tend to gravitate towards `buf`.

The consequence is that anyone willing to call `sellGem` with a value larger than `buf` should take care of potential
front-running transactions by bundling it with an optional liquidity increase (`fill`).

#### 2. No Slippage Protection

Swaps in `DssLitePsm` are generally not subject to slippage. The only exception is an increase of the swapping fees
`tin` and/or `tout`. That can be done through an Executive Spell, which is an on-chain smart contract that can be
permissionlessly _cast_ (executed) after following the Governance process, or, if a `DssLitePsmBeam` is in place, by
a facilitator at any time, within the boundaries set by governance.

If Alice sends a swap transaction and a fee increase lands before her transaction, she will either pay more Dai when
buying gems or receive less Dai when selling gems than the originally expected.

Without a beam this is a highly unlikely scenario. In either case, users or aggregators are able to handle this issue
through a wrapper contract.

#### 3. No Support for Upgradeable Gems

We no longer have a dedicated `GemJoin` contract to normalize different token implementations. For instance, we lost the
capacity to identify upgrades in upgradeable tokens when compared to the previous iteration of the [PSM][gem-join-8].

On the other hand, non-upgradeable gems that [do not return `true` on `transfer`/`transferFrom`][weird-erc20] were not
previously supported, but we removed such restriction in this iteration.

#### 4. Emergency Shutdown

`DssLitePsm` assumes the ESM threshold is set large enough prior to its deployment, so Emergency Shutdown can never be
called.

## Bounded External Access (`DssLitePsmBeam`)

`DssLitePsmBeam` lets a facilitator update `tin`, `tout` and `buf` of a single `DssLitePsm` instance without a
governance spell, within boundaries set by governance. Governance must `rely` the beam on the `DssLitePsm` instance it manages.
Since fee changes no longer require a spell, pending swaps can be affected at any time (see [No Slippage Protection](#2-no-slippage-protection)).

Facilitators (`buds`) call `set(tin, tout, buf)` with the desired value for each parameter. A value equal to the
current one leaves that parameter untouched (and unchecked). The whole call reverts if any of the changes violates a
boundary.

Since every call carries all 3 values, a facilitator transaction prepared before governance changes one of them would
set it back to the stale value, as long as it is within the boundaries.

Changing `buf` does not mint or burn Dai by itself: the permissionless `fill()` and `trim()` still need to be called,
and minting remains bounded by the debt ceiling of the ilk, managed by AutoLine. The beam deliberately does
not manage AutoLine, so its parameters are expected to be considered when setting the `buf` boundaries and `buf`.

### Boundaries

Governance `file`s the constraints for each parameter, in the same precision as the parameter itself (`wad`):

| Constraint | Description                                                                         |
| :--------- | :---------------------------------------------------------------------------------- |
| `min`      | Minimum value a facilitator can set.                                                |
| `max`      | Maximum value a facilitator can set. Cannot exceed `1 * WAD` (100%) for fees.       |
| `step`     | Maximum change in a single update, from the current value clamped to `[min, max]`. While zero, the parameter cannot be updated. |

If the current value lies outside `[min, max]` (e.g.: governance has set it directly), the change is measured from the
nearest bound. This means a facilitator can bring such a value back within the boundaries in a single call. To keep it,
governance should also update the boundaries or set `step` to `0` for that parameter.

There is also a cooldown shared by all parameters and all facilitators (so any call, even one that changes nothing,
delays the next one by any facilitator; a single facilitator is expected):

| Param | Unit    | Description                     |
| :---- | :------ | :------------------------------ |
| `tau` | s       | Cooldown between `set()` calls. |
| `toc` | Unix ts | Last `set()` timestamp. Starts at `0`, so the first `set()` can happen right after initialization. |

### Halted Flows

`DssLitePsmMom` halts swaps by setting `tin` and/or `tout` to `HALTED`. The beam can neither cause nor undo that
(though, depending on the boundaries, a facilitator can still stop some of the flows in practice, e.g. by setting
`buf` to `0` or `tin`/`tout` close to `1 * WAD`):

- `set()` reverts when it tries to change a fee whose current value is `HALTED`. Resuming swaps is up to governance.
- `max` for fees cannot exceed `1 * WAD`, so `HALTED` is never within reach of a facilitator.

The parameters that are not halted can still be updated, by passing `HALTED` (`type(uint256).max`) for the halted
ones, i.e. their current value.

### Disabling the Beam

Governance can disable the beam by any of:

- `diss` every facilitator;
- `file("tau", type(uint64).max)`, an unreachable cooldown;
- `file(id, "step", 0)` for each parameter (or only the ones to be taken out of reach);
- `deny` the beam on the `DssLitePsm` instance.

All of the above are subject to the governance delay. The current `DssLitePsmMom` can only halt swaps: it cannot stop
a facilitator from changing `buf` or the fee of a flow that is not halted.

> **Note**
> An upgrade of `DssLitePsmMom` could be considered, adding new functions to disable the beam (i.e.: filing an
> unreachable `tau`) or to `diss` specific facilitators from it without the governance delay. The new mom would have to
> be a ward of the beam.

## Contributing

The original integration tests fork Ethereum mainnet at block 20,384,902, before the first USDC migration.
Set `ETH_RPC_URL` to an archive RPC that can serve this block.

```bash
ETH_RPC_URL='...' forge test -vvv
```

You can also use a `.env` file for that (see `.env.example`):

```bash
# .env
ETH_RPC_URL='...'
```

Then simply run:
```bash
forge test -vvv
```

[psm]: https://github.com/makerdao/dss-psm/blob/master/src/psm.sol
[psm-v2]: https://github.com/makerdao/dss-psm/blob/v2/src/psm.sol
[auto-line]: https://etherscan.io/address/0xc7bdd1f2b16447dcf3de045c4a039a60ec2f0ba3
[gem-join-8]: https://github.com/makerdao/dss-psm/blob/master/src/join-8-auth.sol#L36
[weird-erc20]: https://github.com/d-xo/weird-erc20/#missing-return-values
