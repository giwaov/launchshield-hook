import { defineChain } from "viem";
import { cfg } from "./config.js";

export const xLayer = defineChain({
  id: cfg.chainId,
  name: cfg.chainName,
  nativeCurrency: { name: "OKB", symbol: "OKB", decimals: 18 },
  rpcUrls: {
    default: { http: [cfg.rpcUrl] }
  },
  blockExplorers: {
    default: { name: "OKLink", url: cfg.explorerUrl }
  }
});
