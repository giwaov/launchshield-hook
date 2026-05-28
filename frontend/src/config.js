export const cfg = {
  chainId: 196,
  chainHex: "0xc4",
  chainName: "X Layer Mainnet",
  rpcUrl: "https://rpc.xlayer.tech",
  explorerUrl: "https://www.oklink.com/xlayer",
  contracts: {
    poolManager: "0x360E68faCcca8cA495c1B759Fd9EEe466db9FB32",
    launchToken: "0xa51b8Cfe195167d9F1968fbc22F415A0EbAE0c01",
    hook: "0x681f15dEFd3a941D2CA4c9262641AD4d3baA4Ac0",
    terminal: "0x8Acb3583587d2DD1B1f2D74fDfF97978dcc9D76C"
  },
  pool: {
    currency0: "0x0000000000000000000000000000000000000000",
    currency1: "0xa51b8Cfe195167d9F1968fbc22F415A0EbAE0c01",
    fee: 8388608,
    tickSpacing: 60,
    id: "0xa60d776b1bba24632d3b79398efcc1e6972397f4d07ac2a3e4ba116e6af22a4a"
  },
  launch: {
    symbol: "SHIELD",
    maxBuyScore: 250,
    cooldownSeconds: 30,
    shieldMinutes: 30,
    decayMinutes: 20
  },
  protectedMarkets: [
    {
      id: "shield",
      name: "Featured Launch Asset",
      symbol: "SHIELD",
      baseSymbol: "SHIELD",
      quoteSymbol: "OKB",
      pair: "OKB / SHIELD",
      status: "Live protected pool",
      description: "First live market running through LaunchShield on X Layer mainnet.",
      contracts: {
        launchToken: "0xa51b8Cfe195167d9F1968fbc22F415A0EbAE0c01",
        hook: "0x681f15dEFd3a941D2CA4c9262641AD4d3baA4Ac0",
        terminal: "0x8Acb3583587d2DD1B1f2D74fDfF97978dcc9D76C"
      },
      pool: {
        currency0: "0x0000000000000000000000000000000000000000",
        currency1: "0xa51b8Cfe195167d9F1968fbc22F415A0EbAE0c01",
        fee: 8388608,
        tickSpacing: 60,
        id: "0xa60d776b1bba24632d3b79398efcc1e6972397f4d07ac2a3e4ba116e6af22a4a"
      }
    }
  ]
};
