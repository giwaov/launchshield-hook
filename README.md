# LaunchShield

LaunchShield is an AI-monitored Uniswap v4 hook for protected fair launches on X Layer.

It gives new token pools a launch shield: decaying launch fees, per-wallet cooldowns, early max-buy checks, bot-pressure telemetry, and a public AI launch-risk desk.

## Why It Stands Out

Token launches are one of the clearest use cases for Uniswap v4 hooks. LaunchShield makes the hook the enforcement layer and the AI keeper the explanation layer.

- `beforeSwap` enforces early buy cooldowns and max-buy limits.
- `beforeSwap` also returns a dynamic launch fee that decays from opening fee to base fee.
- `afterSwap` records buys, sells, active buyers, buy pressure, rapid-buy streaks, and shield level.
- The terminal lets users test protected native OKB buys against the launch pool.
- The frontend turns hook telemetry into a launch control room with a rule-based AI brief.

## Contracts

- `src/LaunchShieldHook.sol` - Uniswap v4 hook for protected launches.
- `src/LaunchShieldTerminal.sol` - public terminal for native OKB protected buys and liquidity seeding.
- `src/LaunchToken.sol` - sample launch token for demo deployments.

## Launch Phases

| Phase | Behavior |
| --- | --- |
| Opening | High launch fee decays over time |
| Cooling | Base fee returns, but early shield rules remain active |
| Shielded | Rapid/large buy pressure triggers the shield fee |
| Open Market | Launch protections expire and pool behaves normally |

## X Layer Infrastructure

- PoolManager: `0x360E68faCcca8cA495c1B759Fd9EEe466db9FB32`

## Live Deployment

- LaunchToken: `0xa51b8Cfe195167d9F1968fbc22F415A0EbAE0c01`
- LaunchShieldHook: `0x681f15dEFd3a941D2CA4c9262641AD4d3baA4Ac0`
- LaunchShieldTerminal: `0x8Acb3583587d2DD1B1f2D74fDfF97978dcc9D76C`
- PoolId: `0xa60d776b1bba24632d3b79398efcc1e6972397f4d07ac2a3e4ba116e6af22a4a`

## Test

Install Foundry dependencies after cloning:

```powershell
forge install foundry-rs/forge-std openzeppelin/uniswap-hooks akshatmittal/hookmate
```

```powershell
forge test -vv
```

Current result: `12 passed; 0 failed`.

## Deploy

Do not paste private keys into chat or commit them. Set your deployer key locally:

```powershell
cd C:\Users\DELL\aibtc-godmode\submissions\launchshield-hook
$env:PRIVATE_KEY="0xYOUR_PRIVATE_KEY"
forge script script/00_DeployLaunchShieldDemo.s.sol:DeployLaunchShieldDemoScript --rpc-url https://rpc.xlayer.tech --broadcast
```

The script deploys:

1. `LaunchToken`
2. `LaunchShieldHook`
3. `LaunchShieldTerminal`
4. A native OKB / launch-token dynamic-fee v4 pool
5. Initial full-range liquidity
6. LaunchShield configuration

Default seed liquidity uses about `0.01 OKB`. If you previously set `SEED_LIQUIDITY` in PowerShell, reset it before deploying:

```powershell
$env:SEED_LIQUIDITY="10000000000000000"
$env:SEED_OKB_MAX="10000000000000000"
```

After deployment, paste the printed addresses into `frontend/config.js`.

## Frontend

The frontend is static and Vercel-ready.

```powershell
cd frontend
vercel deploy --prebuilt --prod --yes
```

Before deploying, update:

```js
contracts: {
  launchToken: "0x...",
  hook: "0x...",
  terminal: "0x..."
},
pool: {
  currency0: "0x0000000000000000000000000000000000000000",
  currency1: "0x...",
  id: "0x..."
}
```

## Demo Flow

1. Connect OKX Wallet or any EVM wallet.
2. Switch to X Layer mainnet.
3. Buy the demo launch token with native OKB.
4. Refresh Launch Telemetry.
5. Show the AI Launch Brief explaining launch phase, risk, and recommended action.

## Hackathon Fit

LaunchShield is built around Uniswap v4 hooks and deployed on X Layer. It creates a marketable product for token teams: launch a pool with built-in fair-launch controls and an AI risk desk from block one.
