/// Yeti Arena: AI agent battle game where every action buys and burns YETIF.
///
/// The SUI -> YETIF swaps happen client-side (Cetus aggregator) in the same
/// programmable transaction that calls these functions. This module receives
/// the swapped YETIF coins, burns one part, and pools the other part as rewards.
module yeti_arena::arena;

use std::string::String;
use sui::balance::{Self, Balance};
use sui::coin::{Self, Coin};
use sui::event;
use sui::table::{Self, Table};

// ===== Constants =====

/// Tokens sent here are permanently unrecoverable (no one holds this key).
const BURN_ADDRESS: address = @0xdead;

const BASE_STAT: u64 = 5;
const MAX_STAT: u64 = 20;

const STAT_STRENGTH: u8 = 0;
const STAT_CUNNING: u8 = 1;
const STAT_CHILL: u8 = 2;

const ACTION_MINT: u8 = 0;
const ACTION_TRAIN: u8 = 1;

// ===== Errors =====

const ENotOwner: u64 = 1;
const EBurnTooLow: u64 = 2;
const EBadStat: u64 = 3;
const ELengthMismatch: u64 = 4;
const ENoReward: u64 = 5;
const EMaxStat: u64 = 6;
const EPoolTooLow: u64 = 7;

// ===== Objects =====

public struct AdminCap has key, store { id: UID }

/// Held by the backend that resolves Frost Duels.
public struct OracleCap has key, store { id: UID }

/// Shared game state for one meme token type `T` (YETIF).
public struct Arena<phantom T> has key {
    id: UID,
    mint_burn: u64,
    train_burn: u64,
    reward_pool: Balance<T>,
    total_burned: u64,
    burned_by: Table<address, u64>,
    agents_minted: u64,
}

/// A Yeti agent. Shared so the backend can record match results,
/// but only the owner can train it.
public struct Agent has key {
    id: UID,
    owner: address,
    name: String,
    personality: String,
    strength: u64,
    cunning: u64,
    chill: u64,
    wins: u64,
    losses: u64,
    burned: u64,
}

// ===== Events (the leaderboard and live burn counter read these) =====

public struct BurnEvent has copy, drop {
    who: address,
    agent_id: ID,
    action: u8,
    amount: u64,
    total_burned: u64,
}

public struct AgentMinted has copy, drop {
    agent_id: ID,
    owner: address,
    name: String,
}

public struct AgentTrained has copy, drop {
    agent_id: ID,
    stat: u8,
    new_value: u64,
}

public struct MatchRecorded has copy, drop {
    match_id: u64,
    winner: ID,
    loser: ID,
}

public struct PayoutEvent has copy, drop {
    recipient: address,
    amount: u64,
}

// ===== Setup =====

#[test_only]
public fun init_for_testing(ctx: &mut TxContext) { init(ctx) }

fun init(ctx: &mut TxContext) {
    transfer::transfer(AdminCap { id: object::new(ctx) }, ctx.sender());
    transfer::transfer(OracleCap { id: object::new(ctx) }, ctx.sender());
}

/// Create the shared arena for token type `T`. `mint_burn` and `train_burn`
/// are the minimum YETIF amounts (in the token's smallest unit) that must be
/// burned for each action.
public fun create_arena<T>(
    _: &AdminCap,
    mint_burn: u64,
    train_burn: u64,
    ctx: &mut TxContext,
) {
    transfer::share_object(Arena<T> {
        id: object::new(ctx),
        mint_burn,
        train_burn,
        reward_pool: balance::zero<T>(),
        total_burned: 0,
        burned_by: table::new(ctx),
        agents_minted: 0,
    });
}

public fun set_costs<T>(
    _: &AdminCap,
    arena: &mut Arena<T>,
    mint_burn: u64,
    train_burn: u64,
) {
    arena.mint_burn = mint_burn;
    arena.train_burn = train_burn;
}

// ===== Player actions =====

/// Mint a new agent. `burn_coin` and `reward_coin` are the YETIF coins
/// produced by the Cetus swaps earlier in the same transaction.
public fun mint_agent<T>(
    arena: &mut Arena<T>,
    name: String,
    personality: String,
    burn_coin: Coin<T>,
    reward_coin: Coin<T>,
    ctx: &mut TxContext,
) {
    let sender = ctx.sender();
    let uid = object::new(ctx);
    let agent_id = uid.to_inner();

    let required = arena.mint_burn;
    let burned = settle(arena, burn_coin, reward_coin, required, sender, agent_id, ACTION_MINT);
    arena.agents_minted = arena.agents_minted + 1;

    event::emit(AgentMinted { agent_id, owner: sender, name });

    transfer::share_object(Agent {
        id: uid,
        owner: sender,
        name,
        personality,
        strength: BASE_STAT,
        cunning: BASE_STAT,
        chill: BASE_STAT,
        wins: 0,
        losses: 0,
        burned,
    });
}

/// Spend a burn to raise one stat by 1 (0 = strength, 1 = cunning, 2 = chill).
public fun train_agent<T>(
    arena: &mut Arena<T>,
    agent: &mut Agent,
    stat: u8,
    burn_coin: Coin<T>,
    reward_coin: Coin<T>,
    ctx: &mut TxContext,
) {
    let sender = ctx.sender();
    assert!(agent.owner == sender, ENotOwner);

    let new_value = if (stat == STAT_STRENGTH) {
        assert!(agent.strength < MAX_STAT, EMaxStat);
        agent.strength = agent.strength + 1;
        agent.strength
    } else if (stat == STAT_CUNNING) {
        assert!(agent.cunning < MAX_STAT, EMaxStat);
        agent.cunning = agent.cunning + 1;
        agent.cunning
    } else {
        assert!(stat == STAT_CHILL, EBadStat);
        assert!(agent.chill < MAX_STAT, EMaxStat);
        agent.chill = agent.chill + 1;
        agent.chill
    };

    let required = arena.train_burn;
    let agent_id = object::id(agent);
    let burned = settle(arena, burn_coin, reward_coin, required, sender, agent_id, ACTION_TRAIN);
    agent.burned = agent.burned + burned;

    event::emit(AgentTrained { agent_id, stat, new_value });
}

// ===== Backend / admin =====

/// Called by the backend after the LLM resolves a Frost Duel.
public fun record_match(
    _: &OracleCap,
    winner: &mut Agent,
    loser: &mut Agent,
    match_id: u64,
) {
    winner.wins = winner.wins + 1;
    loser.losses = loser.losses + 1;
    event::emit(MatchRecorded {
        match_id,
        winner: object::id(winner),
        loser: object::id(loser),
    });
}

/// Weekly reward payout to the top agents' owners.
public fun payout<T>(
    _: &AdminCap,
    arena: &mut Arena<T>,
    recipients: vector<address>,
    amounts: vector<u64>,
    ctx: &mut TxContext,
) {
    let n = recipients.length();
    assert!(n == amounts.length(), ELengthMismatch);

    let mut i = 0;
    while (i < n) {
        let amount = amounts[i];
        let recipient = recipients[i];
        assert!(arena.reward_pool.value() >= amount, EPoolTooLow);
        let reward = coin::take(&mut arena.reward_pool, amount, ctx);
        transfer::public_transfer(reward, recipient);
        event::emit(PayoutEvent { recipient, amount });
        i = i + 1;
    };
}

// ===== Views =====

public fun total_burned<T>(arena: &Arena<T>): u64 { arena.total_burned }

public fun reward_pool_value<T>(arena: &Arena<T>): u64 { arena.reward_pool.value() }

public fun burned_by<T>(arena: &Arena<T>, who: address): u64 {
    if (arena.burned_by.contains(who)) arena.burned_by[who] else 0
}

public fun agent_owner(agent: &Agent): address { agent.owner }

public fun agent_stats(agent: &Agent): (u64, u64, u64) {
    (agent.strength, agent.cunning, agent.chill)
}

public fun agent_record(agent: &Agent): (u64, u64) { (agent.wins, agent.losses) }

// ===== Internal =====

/// Burn one coin, pool the other, update the ledger, emit the burn event.
fun settle<T>(
    arena: &mut Arena<T>,
    burn_coin: Coin<T>,
    reward_coin: Coin<T>,
    required_burn: u64,
    who: address,
    agent_id: ID,
    action: u8,
): u64 {
    let burned = burn_coin.value();
    assert!(burned >= required_burn, EBurnTooLow);
    assert!(reward_coin.value() > 0, ENoReward);

    arena.total_burned = arena.total_burned + burned;
    if (arena.burned_by.contains(who)) {
        let prev = &mut arena.burned_by[who];
        *prev = *prev + burned;
    } else {
        arena.burned_by.add(who, burned);
    };

    arena.reward_pool.join(reward_coin.into_balance());
    transfer::public_transfer(burn_coin, BURN_ADDRESS);

    event::emit(BurnEvent {
        who,
        agent_id,
        action,
        amount: burned,
        total_burned: arena.total_burned,
    });
    burned
}
