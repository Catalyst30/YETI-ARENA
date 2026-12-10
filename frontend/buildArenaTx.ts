// Yeti Arena: one-transaction "pay SUI -> swap -> burn + pool -> game action".
// NOT yet run against mainnet: test with a tiny amount first.
//
// npm i @mysten/sui @cetusprotocol/aggregator-sdk bn.js
import { Transaction } from "@mysten/sui/transactions";
import { AggregatorClient } from "@cetusprotocol/aggregator-sdk";
import BN from "bn.js";

// ---- Fill these in ----
export const PACKAGE_ID = "0x_YOUR_PUBLISHED_PACKAGE";
export const ARENA_ID = "0x_YOUR_SHARED_ARENA_OBJECT";
export const LOFI_TYPE = "0xf22da9a24ad027cccb5f2d496cbe91de953d363513db08a3a734d361c7c17503::LOFI::LOFI";
export const TREASURY = "0x_YOUR_TREASURY_ADDRESS";
// -----------------------

const SUI_TYPE = "0x2::sui::SUI";
const SLIPPAGE = 0.02; // meme pools are thin: 2%, raise if swaps fail

// Split of the user's SUI payment (must add up to 100)
const BURN_PCT = 50;
const REWARD_PCT = 30;
// remaining 20% goes to TREASURY

const client = new AggregatorClient({});

type Action =
  | { kind: "mint"; name: string; personality: string }
  | { kind: "train"; agentId: string; stat: 0 | 1 | 2 }; // 0 strength, 1 cunning, 2 chill

/** Swap `mist` of SUI into LOFI inside the same tx and return the LOFI coin. */
async function swapToYetif(tx: Transaction, suiCoin: any, mist: bigint) {
  const routers = await client.findRouters({
    from: SUI_TYPE,
    target: LOFI_TYPE,
    amount: new BN(mist.toString()),
    byAmountIn: true,
  });
  if (!routers) throw new Error("No route to LOFI found on Cetus");
  return client.routerSwap({
    routers,
    txb: tx,
    inputCoin: suiCoin,
    slippage: SLIPPAGE,
  });
}

/**
 * Build the full transaction. `totalMist` is the SUI the user pays
 * (1 SUI = 1_000_000_000 MIST).
 */
export async function buildArenaTx(totalMist: bigint, action: Action) {
  const tx = new Transaction();

  const burnMist = (totalMist * BigInt(BURN_PCT)) / 100n;
  const rewardMist = (totalMist * BigInt(REWARD_PCT)) / 100n;
  const treasuryMist = totalMist - burnMist - rewardMist;

  // 1. Split the SUI payment three ways
  const [burnSui, rewardSui, treasurySui] = tx.splitCoins(tx.gas, [
    burnMist,
    rewardMist,
    treasuryMist,
  ]);

  // 2. Swap the burn and reward shares into LOFI through Cetus
  const burnCoin = await swapToYetif(tx, burnSui, burnMist);
  const rewardCoin = await swapToYetif(tx, rewardSui, rewardMist);

  // 3. Treasury keeps its share in SUI
  tx.transferObjects([treasurySui], TREASURY);

  // 4. Game action: contract burns `burnCoin`, pools `rewardCoin`, updates the agent
  if (action.kind === "mint") {
    tx.moveCall({
      target: `${PACKAGE_ID}::arena::mint_agent`,
      typeArguments: [LOFI_TYPE],
      arguments: [
        tx.object(ARENA_ID),
        tx.pure.string(action.name),
        tx.pure.string(action.personality),
        burnCoin,
        rewardCoin,
      ],
    });
  } else {
    tx.moveCall({
      target: `${PACKAGE_ID}::arena::train_agent`,
      typeArguments: [LOFI_TYPE],
      arguments: [
        tx.object(ARENA_ID),
        tx.object(action.agentId),
        tx.pure.u8(action.stat),
        burnCoin,
        rewardCoin,
      ],
    });
  }

  return tx; // sign and execute with the connected wallet (dapp-kit)
}
