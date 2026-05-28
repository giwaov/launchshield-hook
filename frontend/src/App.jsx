import React, { useCallback, useEffect, useMemo, useState } from "react";
import { useConnectModal } from "@rainbow-me/rainbowkit";
import { encodeAbiParameters, isAddress, parseEther } from "viem";
import { useAccount, useChainId, usePublicClient, useSwitchChain, useWalletClient } from "wagmi";
import { cfg } from "./config.js";
import { xLayer } from "./chains.js";

const nativeAddress = "0x0000000000000000000000000000000000000000";

const TOKEN_ABI = [
  {
    type: "function",
    name: "symbol",
    stateMutability: "view",
    inputs: [],
    outputs: [{ type: "string" }]
  },
  {
    type: "function",
    name: "allowance",
    stateMutability: "view",
    inputs: [
      { name: "owner", type: "address" },
      { name: "spender", type: "address" }
    ],
    outputs: [{ type: "uint256" }]
  },
  {
    type: "function",
    name: "approve",
    stateMutability: "nonpayable",
    inputs: [
      { name: "spender", type: "address" },
      { name: "amount", type: "uint256" }
    ],
    outputs: [{ type: "bool" }]
  }
];

const HOOK_ABI = [
  {
    type: "function",
    name: "getLaunchState",
    stateMutability: "view",
    inputs: [{ name: "poolId", type: "bytes32" }],
    outputs: [
      {
        type: "tuple",
        components: [
          { name: "lastSwapTime", type: "uint64" },
          { name: "lastBuyTime", type: "uint64" },
          { name: "buyCount", type: "uint32" },
          { name: "sellCount", type: "uint32" },
          { name: "activeBuyers", type: "uint32" },
          { name: "blockedAttempts", type: "uint32" },
          { name: "rapidBuyStreak", type: "uint16" },
          { name: "shieldLevel", type: "uint8" },
          { name: "currentFee", type: "uint24" },
          { name: "buyPressure", type: "uint256" },
          { name: "sellPressure", type: "uint256" },
          { name: "volumeScore", type: "uint256" }
        ]
      }
    ]
  },
  {
    type: "function",
    name: "phaseLabel",
    stateMutability: "view",
    inputs: [{ name: "poolId", type: "bytes32" }],
    outputs: [{ type: "string" }]
  }
];

const TERMINAL_ABI = [
  {
    type: "function",
    name: "swapExactInput",
    stateMutability: "payable",
    inputs: [
      {
        name: "request",
        type: "tuple",
        components: [
          { name: "payer", type: "address" },
          { name: "recipient", type: "address" },
          {
            name: "key",
            type: "tuple",
            components: [
              { name: "currency0", type: "address" },
              { name: "currency1", type: "address" },
              { name: "fee", type: "uint24" },
              { name: "tickSpacing", type: "int24" },
              { name: "hooks", type: "address" }
            ]
          },
          { name: "zeroForOne", type: "bool" },
          { name: "amountIn", type: "uint128" },
          { name: "amountOutMinimum", type: "uint128" },
          { name: "hookData", type: "bytes" }
        ]
      },
      { name: "deadline", type: "uint256" }
    ],
    outputs: [{ type: "uint256" }]
  }
];

const emptyState = {
  buyCount: 0,
  sellCount: 0,
  activeBuyers: 0,
  blockedAttempts: 0,
  rapidBuyStreak: 0,
  shieldLevel: 0,
  currentFee: 3000,
  buyPressure: 0,
  sellPressure: 0,
  volumeScore: 0
};

const defaultLaunch = cfg.protectedMarkets?.[0] || cfg.launches?.[0] || {
  id: "shield",
  name: "Featured Launch Asset",
  symbol: cfg.launch.symbol,
  baseSymbol: cfg.launch.symbol,
  quoteSymbol: "OKB",
  pair: `OKB / ${cfg.launch.symbol}`,
  status: "Live protected pool",
  description: "First live market running through LaunchShield on X Layer mainnet.",
  contracts: cfg.contracts,
  pool: cfg.pool
};

const hasDeploy = (launch = defaultLaunch) =>
  [launch.contracts.launchToken, launch.contracts.hook, launch.contracts.terminal, launch.pool.currency1].every(isAddress);

const short = (address) => (isAddress(address) ? `${address.slice(0, 6)}...${address.slice(-4)}` : "Not deployed");
const shortValue = (value) => (value ? `${String(value).slice(0, 8)}...${String(value).slice(-6)}` : "Not set");
const toFee = (fee) => `${(Number(fee || 3000) / 10000).toFixed(2)}%`;
const deadline = () => Math.floor(Date.now() / 1000) + 600;
const field = (data, key, index) => data?.[key] ?? data?.[index] ?? emptyState[key];
const explorerAddress = (address) => `${cfg.explorerUrl}/address/${address}`;
const marketPair = (market, tokenSymbol = market.symbol) => `${market.quoteSymbol || "OKB"} / ${tokenSymbol}`;
const poolIdPattern = /^0x[0-9a-fA-F]{64}$/;
const savedMarketsKey = "launchshield:protectedMarkets";
const baseMarkets = cfg.protectedMarkets || cfg.launches || [defaultLaunch];
const emptyMarketDraft = {
  name: "",
  symbol: "",
  quoteSymbol: "OKB",
  tokenAddress: "",
  hookAddress: "",
  terminalAddress: "",
  poolId: "",
  currency0: nativeAddress,
  currency1: "",
  fee: "8388608",
  tickSpacing: "60"
};

function loadSavedMarkets() {
  try {
    return JSON.parse(window.localStorage.getItem(savedMarketsKey) || "[]");
  } catch {
    return [];
  }
}

function marketFromDraft(draft) {
  const symbol = draft.symbol.trim().toUpperCase();
  const quoteSymbol = draft.quoteSymbol.trim().toUpperCase() || "OKB";
  const launchToken = draft.tokenAddress.trim();
  const currency1 = draft.currency1.trim() || launchToken;
  const poolId = draft.poolId.trim();

  return {
    id: `market-${launchToken.toLowerCase()}-${poolId.slice(2, 10).toLowerCase()}`,
    name: draft.name.trim() || `${symbol} Protected Market`,
    symbol,
    baseSymbol: symbol,
    quoteSymbol,
    pair: `${quoteSymbol} / ${symbol}`,
    status: "Imported protected market",
    description: "User-added LaunchShield market with deployed X Layer contracts.",
    userAdded: true,
    contracts: {
      launchToken,
      hook: draft.hookAddress.trim(),
      terminal: draft.terminalAddress.trim()
    },
    pool: {
      currency0: draft.currency0.trim() || nativeAddress,
      currency1,
      fee: Number(draft.fee || 8388608),
      tickSpacing: Number(draft.tickSpacing || 60),
      id: poolId
    }
  };
}

function validateMarketDraft(draft) {
  const launchToken = draft.tokenAddress.trim();
  const currency0 = draft.currency0.trim() || nativeAddress;
  const currency1 = draft.currency1.trim() || launchToken;

  if (!draft.symbol.trim()) return "Enter the token symbol.";
  if (!isAddress(launchToken)) return "Enter a valid token address.";
  if (!isAddress(draft.hookAddress.trim())) return "Enter a valid hook address.";
  if (!isAddress(draft.terminalAddress.trim())) return "Enter a valid terminal address.";
  if (!isAddress(currency0)) return "Enter a valid currency0 address.";
  if (!isAddress(currency1)) return "Enter a valid currency1 address.";
  if (!poolIdPattern.test(draft.poolId.trim())) return "Pool id must be a bytes32 value.";
  if (!Number.isFinite(Number(draft.fee)) || Number(draft.fee) < 0) return "Enter a valid pool fee.";
  if (!Number.isFinite(Number(draft.tickSpacing)) || Number(draft.tickSpacing) <= 0) return "Enter a valid tick spacing.";
  return "";
}

function poolKey(launch) {
  return {
    currency0: launch.pool.currency0 || nativeAddress,
    currency1: launch.pool.currency1 || launch.contracts.launchToken,
    fee: launch.pool.fee,
    tickSpacing: launch.pool.tickSpacing,
    hooks: launch.contracts.hook
  };
}

function WalletButton({ ConnectButton }) {
  return (
    <ConnectButton.Custom>
      {({ account, chain, mounted, openAccountModal, openChainModal, openConnectModal }) => {
        const ready = mounted;
        const connected = ready && account && chain;

        if (!connected) {
          return (
            <button className="wallet-button" type="button" onClick={openConnectModal}>
              <span className="dot"></span>
              <span>Connect wallet</span>
            </button>
          );
        }

        if (chain.unsupported) {
          return (
            <button className="wallet-button wrong-network" type="button" onClick={openChainModal}>
              <span className="dot"></span>
              <span>Switch network</span>
            </button>
          );
        }

        return (
          <button className="wallet-button" type="button" onClick={openAccountModal}>
            <span className="dot connected"></span>
            <span>{account.displayName}</span>
          </button>
        );
      }}
    </ConnectButton.Custom>
  );
}

export default function App({ ConnectButton }) {
  const [selectedLaunchId, setSelectedLaunchId] = useState(defaultLaunch.id);
  const [tradeMode, setTradeMode] = useState("buy");
  const [amount, setAmount] = useState("0.001");
  const [symbol, setSymbol] = useState(defaultLaunch.symbol);
  const [phase, setPhase] = useState("Reading mainnet");
  const [launchState, setLaunchState] = useState(emptyState);
  const [customMarkets, setCustomMarkets] = useState(loadSavedMarkets);
  const [marketDraft, setMarketDraft] = useState(emptyMarketDraft);
  const [marketMessage, setMarketMessage] = useState("");
  const [status, setStatus] = useState({
    message: "",
    tone: "ok"
  });

  const { address, isConnected } = useAccount();
  const chainId = useChainId();
  const publicClient = usePublicClient({ chainId: cfg.chainId });
  const { data: walletClient } = useWalletClient({ chainId: cfg.chainId });
  const { openConnectModal } = useConnectModal();
  const { switchChainAsync } = useSwitchChain();
  const launchList = useMemo(() => [...baseMarkets, ...customMarkets], [customMarkets]);
  const selectedLaunch = useMemo(
    () => launchList.find((launch) => launch.id === selectedLaunchId) || defaultLaunch,
    [launchList, selectedLaunchId]
  );
  const quoteSymbol = selectedLaunch.quoteSymbol || "OKB";
  const spendSymbol = tradeMode === "buy" ? quoteSymbol : symbol;
  const receiveSymbol = tradeMode === "buy" ? symbol : quoteSymbol;
  const actionLabel = !isConnected
    ? "Connect wallet to trade"
    : tradeMode === "buy"
      ? "Buy through LaunchShield"
      : `Sell ${symbol} through LaunchShield`;

  const updateMarketDraft = (key, value) => {
    setMarketDraft((draft) => ({
      ...draft,
      [key]: value,
      ...(key === "tokenAddress" && !draft.currency1 ? { currency1: value } : {})
    }));
  };

  const saveMarket = (event) => {
    event.preventDefault();
    const error = validateMarketDraft(marketDraft);
    if (error) {
      setMarketMessage(error);
      return;
    }

    const nextMarket = marketFromDraft(marketDraft);
    const nextMarkets = [...customMarkets.filter((market) => market.id !== nextMarket.id), nextMarket];
    setCustomMarkets(nextMarkets);
    window.localStorage.setItem(savedMarketsKey, JSON.stringify(nextMarkets));
    setSelectedLaunchId(nextMarket.id);
    setTradeMode("buy");
    setMarketDraft(emptyMarketDraft);
    setMarketMessage(`${nextMarket.pair} added. It is now the selected protected market.`);
  };

  const clearCustomMarkets = () => {
    setCustomMarkets([]);
    window.localStorage.removeItem(savedMarketsKey);
    setSelectedLaunchId(defaultLaunch.id);
    setMarketMessage("User-added markets cleared.");
  };

  const stats = useMemo(() => {
    const shieldLevel = Number(field(launchState, "shieldLevel", 7));
    const fee = Number(field(launchState, "currentFee", 8));
    const buyCount = Number(field(launchState, "buyCount", 2));
    const activeBuyers = Number(field(launchState, "activeBuyers", 4));
    const buyPressure = Number(field(launchState, "buyPressure", 9));
    const blockedAttempts = Number(field(launchState, "blockedAttempts", 5));
    const colors = ["#45f79a", "#72b7ff", "#f4cb54", "#ff6f61"];
    const widths = ["12%", "36%", "66%", "100%"];

    return {
      shieldLevel,
      fee,
      buyCount,
      activeBuyers,
      buyPressure,
      blockedAttempts,
      riskWidth: widths[shieldLevel] || widths[3],
      riskColor: colors[shieldLevel] || colors[3]
    };
  }, [launchState]);

  const aiBrief = useMemo(() => {
    const recommendations = [];
    let title = "Marshal: launch ready";
    let body = "LaunchShield is configured to enforce decaying launch fees, per-wallet cooldowns, and early max-buy checks.";

    if (!hasDeploy(selectedLaunch)) {
      title = "Marshal: live pool unavailable";
      body = "The configured mainnet pool could not be verified from the current app config.";
      recommendations.push("Check the deployed hook, terminal, token, and pool id.");
    } else if (stats.shieldLevel >= 3) {
      title = "Marshal: shielded conditions";
      body = `Buy pressure is elevated at ${stats.buyPressure}. The pool is charging the shield fee to slow toxic early flow.`;
      recommendations.push("Keep launch shield active until rapid buy pressure cools.");
      recommendations.push("Watch buyer concentration before adding more liquidity.");
    } else if (stats.blockedAttempts > 0) {
      title = "Marshal: sniper behavior detected";
      body = `${stats.blockedAttempts} early attempt has been blocked by cooldown or max-buy rules. The launch controls are doing useful work.`;
      recommendations.push("Share the public dashboard to show launch fairness.");
    } else if (phase === "Opening") {
      title = "Marshal: opening phase healthy";
      body = `The launch is still in the fee-decay window. Current fee is ${toFee(stats.fee)}, with ${stats.activeBuyers} active buyer(s).`;
      recommendations.push("Let the fee decay continue before declaring open market.");
    } else {
      title = "Marshal: open market conditions";
      body = "Launch risk is low. The pool has moved out of the highest-protection phase.";
      recommendations.push("Consider lowering launch-room messaging and switching to normal market monitoring.");
    }

    const confidence = hasDeploy(selectedLaunch)
      ? Math.min(96, 62 + stats.activeBuyers * 4 + stats.buyCount * 2 + stats.shieldLevel * 8)
      : 0;

    return { title, body, recommendations, confidence };
  }, [phase, selectedLaunch, stats]);

  const loadTokenSymbol = useCallback(async () => {
    setSymbol(selectedLaunch.symbol);
    if (!hasDeploy(selectedLaunch) || !publicClient) return;
    const nextSymbol = await publicClient
      .readContract({
        address: selectedLaunch.contracts.launchToken,
        abi: TOKEN_ABI,
        functionName: "symbol"
      })
      .catch(() => selectedLaunch.symbol);
    setSymbol(nextSymbol);
  }, [publicClient, selectedLaunch]);

  const refreshLaunch = useCallback(async () => {
    if (!hasDeploy(selectedLaunch) || !publicClient) {
      setLaunchState(emptyState);
      setPhase("Unavailable");
      return;
    }

    const [nextState, nextPhase] = await Promise.all([
      publicClient.readContract({
        address: selectedLaunch.contracts.hook,
        abi: HOOK_ABI,
        functionName: "getLaunchState",
        args: [selectedLaunch.pool.id]
      }),
      publicClient
        .readContract({
          address: selectedLaunch.contracts.hook,
          abi: HOOK_ABI,
          functionName: "phaseLabel",
          args: [selectedLaunch.pool.id]
        })
        .catch(() => "Opening")
    ]);

    setLaunchState(nextState);
    setPhase(nextPhase);
  }, [publicClient, selectedLaunch]);

  const trade = async () => {
    if (!isConnected) {
      openConnectModal?.();
      return;
    }
    if (!hasDeploy(selectedLaunch)) return setStatus({ message: "The selected protected market config is unavailable.", tone: "bad" });

    const parsedAmount = parseEther(amount || "0");
    if (parsedAmount <= 0n) return setStatus({ message: `Enter a ${spendSymbol} amount greater than zero.`, tone: "bad" });

    if (chainId !== cfg.chainId) {
      setStatus({ message: "Switching wallet to X Layer mainnet...", tone: "ok" });
      await switchChainAsync({ chainId: cfg.chainId });
    }

    if (!walletClient || !publicClient) {
      setStatus({ message: "Wallet client is not ready yet. Try again in a moment.", tone: "bad" });
      return;
    }

    if (tradeMode === "sell") {
      const allowance = await publicClient.readContract({
        address: selectedLaunch.contracts.launchToken,
        abi: TOKEN_ABI,
        functionName: "allowance",
        args: [address, selectedLaunch.contracts.terminal]
      });

      if (allowance < parsedAmount) {
        setStatus({ message: `Approving ${symbol} for LaunchShield terminal...`, tone: "ok" });
        const approveHash = await walletClient.writeContract({
          account: address,
          chain: xLayer,
          address: selectedLaunch.contracts.launchToken,
          abi: TOKEN_ABI,
          functionName: "approve",
          args: [selectedLaunch.contracts.terminal, parsedAmount]
        });
        await publicClient.waitForTransactionReceipt({ hash: approveHash });
        setStatus({ message: `${symbol} approved. Sending protected sell...`, tone: "ok" });
      }
    }

    const hookData = encodeAbiParameters([{ type: "address" }], [address]);
    const request = {
      payer: address,
      recipient: address,
      key: poolKey(selectedLaunch),
      zeroForOne: tradeMode === "buy",
      amountIn: parsedAmount,
      amountOutMinimum: 0n,
      hookData
    };

    setStatus({ message: `Sending protected ${tradeMode} through LaunchShield...`, tone: "ok" });
    const hash = await walletClient.writeContract({
      account: address,
      chain: xLayer,
      address: selectedLaunch.contracts.terminal,
      abi: TERMINAL_ABI,
      functionName: "swapExactInput",
      args: [request, BigInt(deadline())],
      value: tradeMode === "buy" ? parsedAmount : 0n
    });

    setStatus({ message: `${tradeMode === "buy" ? "Buy" : "Sell"} sent: ${short(hash)}`, tone: "ok" });
    await publicClient.waitForTransactionReceipt({ hash });
    setStatus({ message: `${tradeMode === "buy" ? "Buy" : "Sell"} confirmed. Launch telemetry updated.`, tone: "ok" });
    await refreshLaunch();
  };

  useEffect(() => {
    loadTokenSymbol();
    refreshLaunch();
  }, [loadTokenSymbol, refreshLaunch]);

  return (
    <main className="shell">
      <header className="topbar">
        <a className="brand" href="#top" aria-label="LaunchShield home">
          <span className="brand-mark">LS</span>
          <span>
            <strong>LaunchShield</strong>
            <small>fair launches from block one</small>
          </span>
        </a>
        <nav>
          <a href="#markets">Markets</a>
          <a href="#terminal">Trade</a>
          <a href="#risk">Risk</a>
          <a href="#proof">Verify</a>
        </nav>
        <WalletButton ConnectButton={ConnectButton} />
      </header>

      <section id="top" className="hero">
        <div>
          <p className="eyebrow">Uniswap v4 Hook on X Layer</p>
          <h1>Protected markets for fair launches.</h1>
          <p className="hero-text">
            LaunchShield lets teams list real launch markets on X Layer with decaying opening fees,
            anti-sniper checks, and public hook telemetry.
          </p>
          <div className="hero-actions">
            <a className="primary-link" href="#markets">View protected markets</a>
            <a className="secondary-link" href="#proof">Verify hook</a>
          </div>
        </div>
        <div className="launch-visual" aria-label="Live LaunchShield market summary">
          <div className="market-card">
            <span className="live-dot"></span>
            <p className="eyebrow">Live protected pool</p>
            <h2>{marketPair(selectedLaunch, symbol)}</h2>
            <dl>
              <div>
                <dt>Phase</dt>
                <dd>{phase}</dd>
              </div>
              <div>
                <dt>Current fee</dt>
                <dd>{toFee(stats.fee)}</dd>
              </div>
              <div>
                <dt>Buys</dt>
                <dd>{stats.buyCount}</dd>
              </div>
              <div>
                <dt>Sniper blocks</dt>
                <dd>{stats.blockedAttempts}</dd>
              </div>
            </dl>
            <div className="market-tags">
              <span>Decaying fee</span>
              <span>Cooldown checks</span>
              <span>Max-buy scoring</span>
            </div>
          </div>
        </div>
      </section>

      <section id="markets" className="market-directory">
        <div className="section-copy">
          <p className="eyebrow">Protected markets</p>
          <h2>Real pools, real hook addresses.</h2>
          <p className="muted">
            LaunchShield is a market registry. A market appears here only when its token, pool id,
            hook, and swap terminal are deployed on X Layer.
          </p>
        </div>
        <div className="market-list">
          {launchList.map((market) => (
            <button
              className={`protected-market ${selectedLaunch.id === market.id ? "active" : ""}`}
              type="button"
              key={market.id}
              onClick={() => {
                setSelectedLaunchId(market.id);
                setTradeMode("buy");
                setStatus({ message: "" });
              }}
            >
              <span>{market.status}</span>
              <strong>{market.pair || marketPair(market)}</strong>
              <small>{market.name}</small>
              <p>{market.description}</p>
              <dl>
                <div>
                  <dt>Token</dt>
                  <dd>{short(market.contracts.launchToken)}</dd>
                </div>
                <div>
                  <dt>Hook</dt>
                  <dd>{short(market.contracts.hook)}</dd>
                </div>
                <div>
                  <dt>Terminal</dt>
                  <dd>{short(market.contracts.terminal)}</dd>
                </div>
                <div>
                  <dt>Pool id</dt>
                  <dd>{shortValue(market.pool.id)}</dd>
                </div>
              </dl>
            </button>
          ))}
          <details className="market-import">
            <summary>Add deployed market</summary>
            <form onSubmit={saveMarket}>
              <div className="compact-inputs">
                <label>
                  Market name
                  <input
                    value={marketDraft.name}
                    onChange={(event) => updateMarketDraft("name", event.target.value)}
                    placeholder="My Token Launch"
                  />
                </label>
                <label>
                  Token symbol
                  <input
                    value={marketDraft.symbol}
                    onChange={(event) => updateMarketDraft("symbol", event.target.value)}
                    placeholder="TOKEN"
                  />
                </label>
                <label>
                  Quote symbol
                  <input
                    value={marketDraft.quoteSymbol}
                    onChange={(event) => updateMarketDraft("quoteSymbol", event.target.value)}
                    placeholder="OKB"
                  />
                </label>
              </div>
              <label>
                Token address
                <input
                  value={marketDraft.tokenAddress}
                  onChange={(event) => updateMarketDraft("tokenAddress", event.target.value)}
                  placeholder="0x..."
                />
              </label>
              <div className="compact-inputs">
                <label>
                  Hook address
                  <input
                    value={marketDraft.hookAddress}
                    onChange={(event) => updateMarketDraft("hookAddress", event.target.value)}
                    placeholder="0x..."
                  />
                </label>
                <label>
                  Terminal address
                  <input
                    value={marketDraft.terminalAddress}
                    onChange={(event) => updateMarketDraft("terminalAddress", event.target.value)}
                    placeholder="0x..."
                  />
                </label>
              </div>
              <label>
                Pool id
                <input
                  value={marketDraft.poolId}
                  onChange={(event) => updateMarketDraft("poolId", event.target.value)}
                  placeholder="0x..."
                />
              </label>
              <div className="compact-inputs">
                <label>
                  Currency0
                  <input
                    value={marketDraft.currency0}
                    onChange={(event) => updateMarketDraft("currency0", event.target.value)}
                  />
                </label>
                <label>
                  Currency1
                  <input
                    value={marketDraft.currency1}
                    onChange={(event) => updateMarketDraft("currency1", event.target.value)}
                    placeholder="Token address"
                  />
                </label>
              </div>
              <div className="compact-inputs">
                <label>
                  Fee
                  <input
                    inputMode="numeric"
                    value={marketDraft.fee}
                    onChange={(event) => updateMarketDraft("fee", event.target.value)}
                  />
                </label>
                <label>
                  Tick spacing
                  <input
                    inputMode="numeric"
                    value={marketDraft.tickSpacing}
                    onChange={(event) => updateMarketDraft("tickSpacing", event.target.value)}
                  />
                </label>
              </div>
              <div className="market-import-actions">
                <button className="primary-action" type="submit">Save market</button>
                {customMarkets.length > 0 ? (
                  <button className="secondary-action" type="button" onClick={clearCustomMarkets}>
                    Clear added markets
                  </button>
                ) : null}
              </div>
              {marketMessage ? <p className="market-message">{marketMessage}</p> : null}
            </form>
          </details>
        </div>
      </section>

      <section id="terminal" className="workbench">
        <div className="panel buy-panel">
          <div className="panel-title">
            <div>
              <p className="eyebrow">Selected market</p>
              <h2>{marketPair(selectedLaunch, symbol)}</h2>
            </div>
            <span className="pill">{symbol}</span>
          </div>
          <p className="muted">
            Buy with {quoteSymbol} or sell {symbol} back through the selected market terminal.
          </p>
          <div className="trade-card">
            <div className="mode-switch" role="group" aria-label="Trade mode">
              {["buy", "sell"].map((mode) => (
                <button
                  className={tradeMode === mode ? "active" : ""}
                  type="button"
                  key={mode}
                  onClick={() => {
                    setTradeMode(mode);
                    setAmount(mode === "buy" ? "0.001" : "1");
                  }}
                >
                  {mode === "buy" ? "Buy" : "Sell"}
                </button>
              ))}
            </div>
            <div className="route">
              <div>
                <small>Spend</small>
                <strong>{spendSymbol}</strong>
              </div>
              <span>&rarr;</span>
              <div>
                <small>Receive</small>
                <strong>{receiveSymbol}</strong>
              </div>
            </div>
            <label htmlFor="amountInput">Amount in</label>
            <input id="amountInput" inputMode="decimal" value={amount} onChange={(event) => setAmount(event.target.value)} />
            <div className="quick-amounts">
              {(tradeMode === "buy" ? ["0.001", "0.005", "0.01"] : ["1", "10", "100"]).map((value) => (
                <button type="button" key={value} onClick={() => setAmount(value)}>
                  {value}
                </button>
              ))}
            </div>
            <button className="wide primary-action" type="button" onClick={() => trade().catch((error) => setStatus({ message: error.shortMessage || error.message, tone: "bad" }))}>
              {actionLabel}
            </button>
          </div>
          {status.message ? <p className={`status-line ${status.tone === "bad" ? "bad" : ""}`}>{status.message}</p> : null}
        </div>

        <div id="risk" className="panel risk-panel">
          <div className="panel-title">
            <div>
              <p className="eyebrow">Launch telemetry</p>
              <h2>Risk desk</h2>
            </div>
            <button type="button" id="refreshButton" onClick={() => refreshLaunch().catch((error) => setStatus({ message: error.shortMessage || error.message, tone: "bad" }))}>
              Refresh
            </button>
          </div>
          <div className="risk-meter">
            <div id="riskFill" style={{ width: stats.riskWidth, background: stats.riskColor }}></div>
          </div>
          <div className="risk-grid">
            <div>
              <span>Phase</span>
              <strong>{phase}</strong>
            </div>
            <div>
              <span>Current fee</span>
              <strong>{toFee(stats.fee)}</strong>
            </div>
            <div>
              <span>Buys</span>
              <strong>{stats.buyCount}</strong>
            </div>
            <div>
              <span>Buyers</span>
              <strong>{stats.activeBuyers}</strong>
            </div>
            <div>
              <span>Buy pressure</span>
              <strong>{stats.buyPressure}</strong>
            </div>
            <div>
              <span>Sniper blocks</span>
              <strong>{stats.blockedAttempts}</strong>
            </div>
          </div>
        </div>
      </section>

      <section className="metrics" aria-label="Live mainnet status">
        <article>
          <span>Network</span>
          <strong>X Layer mainnet</strong>
        </article>
        <article>
          <span>Pool</span>
          <strong>{marketPair(selectedLaunch, symbol)}</strong>
        </article>
        <article>
          <span>Hook</span>
          <strong>{short(selectedLaunch.contracts.hook)}</strong>
        </article>
        <article>
          <span>Wallet</span>
          <strong>{address ? short(address) : "Disconnected"}</strong>
        </article>
      </section>

      <section id="ai" className="ai-section">
        <div>
          <p className="eyebrow">Launch diagnosis</p>
          <h2>Marshal reads the hook state.</h2>
        </div>
        <div className="brief">
          <div className="brief-head">
            <strong>{aiBrief.title}</strong>
            <span>Confidence {aiBrief.confidence}%</span>
          </div>
          <p>{aiBrief.body}</p>
          <div className="recommendations">
            {aiBrief.recommendations.map((item) => (
              <span key={item}>{item}</span>
            ))}
          </div>
        </div>
      </section>

      <section id="proof" className="proof-band">
        <div className="section-copy">
          <p className="eyebrow">Hook proof</p>
          <h2>Every trade hits the v4 hook.</h2>
        </div>
        <div className="proof-grid">
          <a href={explorerAddress(cfg.contracts.poolManager)} target="_blank" rel="noreferrer">
            <span>PoolManager</span>
            <strong>{short(cfg.contracts.poolManager)}</strong>
          </a>
          <a href={explorerAddress(selectedLaunch.contracts.hook)} target="_blank" rel="noreferrer">
            <span>Hook contract</span>
            <strong>{short(selectedLaunch.contracts.hook)}</strong>
          </a>
          <a href={explorerAddress(selectedLaunch.contracts.terminal)} target="_blank" rel="noreferrer">
            <span>Swap terminal</span>
            <strong>{short(selectedLaunch.contracts.terminal)}</strong>
          </a>
          <article>
            <span>Pool id</span>
            <strong>{shortValue(selectedLaunch.pool.id)}</strong>
          </article>
        </div>
      </section>

      <section className="mainnet-flow">
        <div>
          <p className="eyebrow">How it works</p>
          <h2>Simple mainnet flow.</h2>
        </div>
        <ol>
          <li><strong>Connect</strong><span>Use OKX Wallet or any EVM wallet on X Layer mainnet.</span></li>
          <li><strong>Trade</strong><span>Buy or sell the selected protected market through its terminal.</span></li>
          <li><strong>Verify</strong><span>Refresh telemetry and open the hook or terminal contract on the explorer.</span></li>
          <li><strong>Explain</strong><span>Use Marshal's brief to show why the hook reacted to launch flow.</span></li>
        </ol>
      </section>

      <footer>
        <strong>Built for Hook the Future</strong>
        <span>LaunchShield makes Uniswap v4 hooks useful to every X Layer team preparing a token launch.</span>
      </footer>
    </main>
  );
}
