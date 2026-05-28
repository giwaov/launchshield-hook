# LaunchShield Submission

## One-Line Description

LaunchShield is a launch control room for Uniswap v4 token launches, protecting new X Layer pools with decaying fees, anti-sniper cooldowns, early max-buy limits, and AI launch-risk briefs.

## Project Highlights

- Uses Uniswap v4 `beforeSwap` to enforce launch protections directly inside the swap path.
- Applies dynamic launch fees that decay from opening fee to normal market fee.
- Blocks early spam buys and whale-style max-buy violations.
- Tracks launch telemetry on-chain: buys, sells, active buyers, buy pressure, rapid-buy streaks, and shield level.
- Includes a public terminal for native OKB protected buys.
- Includes Marshal, an AI-style launch assistant that converts hook telemetry into plain-English launch recommendations.

## What Makes It Stand Out

LaunchShield turns v4 hooks into a product every token team understands: safer launches. The hook enforces fairness on-chain, while Marshal explains whether the market is healthy, shielded, or being attacked by early toxic flow.

## Demo Script

Token launches are messy. The first minutes often decide whether a launch looks fair or gets dominated by snipers, bots, and whale wallets.

LaunchShield solves this with a Uniswap v4 hook. During the opening window, buys pass through launch protections: higher decaying fees, wallet cooldown, and max-buy scoring. If buy pressure gets too aggressive, the hook pushes the pool into Shielded mode.

In the demo, I connect a wallet on X Layer, buy the launch token with native OKB, and show the launch telemetry update on-chain. Marshal then explains the state of the launch in plain English and recommends what the team should do next.

The result is not just a hook demo. It is a launch control room for X Layer token teams.
