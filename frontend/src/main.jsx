import React from "react";
import ReactDOM from "react-dom/client";
import "@rainbow-me/rainbowkit/styles.css";
import {
  ConnectButton,
  RainbowKitProvider,
  connectorsForWallets,
  darkTheme
} from "@rainbow-me/rainbowkit";
import { injectedWallet, metaMaskWallet, okxWallet, walletConnectWallet } from "@rainbow-me/rainbowkit/wallets";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { WagmiProvider, createConfig, http } from "wagmi";
import App from "./App.jsx";
import "../styles.css";
import { cfg } from "./config.js";
import { xLayer } from "./chains.js";

const walletConnectProjectId = import.meta.env.VITE_WALLETCONNECT_PROJECT_ID || "";
const wallets = [okxWallet, metaMaskWallet, injectedWallet];

if (walletConnectProjectId) {
  wallets.push(walletConnectWallet);
}

const connectors = connectorsForWallets(
  [
    {
      groupName: "LaunchShield wallets",
      wallets
    }
  ],
  {
    appName: "LaunchShield",
    projectId: walletConnectProjectId || "launchshield-local"
  }
);

const wagmiConfig = createConfig({
  connectors,
  chains: [xLayer],
  transports: {
    [xLayer.id]: http(cfg.rpcUrl)
  },
  ssr: false
});

const queryClient = new QueryClient();
const theme = darkTheme({
  accentColor: "#45f79a",
  accentColorForeground: "#080807",
  borderRadius: "small",
  fontStack: "system"
});

ReactDOM.createRoot(document.getElementById("root")).render(
  <React.StrictMode>
    <WagmiProvider config={wagmiConfig}>
      <QueryClientProvider client={queryClient}>
        <RainbowKitProvider
          appInfo={{ appName: "LaunchShield" }}
          initialChain={xLayer}
          modalSize="compact"
          theme={theme}
        >
          <App ConnectButton={ConnectButton} />
        </RainbowKitProvider>
      </QueryClientProvider>
    </WagmiProvider>
  </React.StrictMode>
);
