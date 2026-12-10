# Yeti Arena

AI agent battle game on Sui. Every mint or training action pays SUI, swaps it to YETIF on Cetus,
burns part of it and pools the rest as weekly rewards.

## Contract
    sui move test
    sui move build
    sui client publish --gas-budget 200000000

After publishing you get an `AdminCap` and `OracleCap` (both sent to your wallet).

1. Create the arena (set the minimum YETIF burn per action, in the token's smallest unit):
   `sui client call --package <PKG> --module arena --function create_arena --type-args <YETIF_TYPE> --args <ADMIN_CAP> <MINT_BURN> <TRAIN_BURN>`
2. Copy the shared `Arena` object id into `frontend/buildArenaTx.ts`.
3. Give the `OracleCap` to the backend wallet that resolves duels (`record_match`).

## Notes
- Burn = transfer to `0xdead` (the team holds the token's treasury cap, not us).
- Leaderboard and live burn counter: read `BurnEvent` events (field `total_burned`).
- Weekly payout: `payout` with AdminCap (centralized on purpose for the hackathon).
- Set `MINT_BURN` and `TRAIN_BURN` low enough that a normal SUI payment clears them at the current YETIF price.
