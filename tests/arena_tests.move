#[test_only]
module yeti_arena::arena_tests;

use sui::coin;
use sui::test_scenario as ts;
use yeti_arena::arena::{Self, Arena, Agent, AdminCap};

public struct YETIF has drop {}

const ADMIN: address = @0xA;
const PLAYER: address = @0xB;

#[test]
fun mint_train_burn_flow() {
    let mut sc = ts::begin(ADMIN);
    arena::init_for_testing(sc.ctx());

    sc.next_tx(ADMIN);
    let cap = sc.take_from_sender<AdminCap>();
    arena::create_arena<YETIF>(&cap, 100, 50, sc.ctx());
    sc.return_to_sender(cap);

    // Player mints an agent: burns 100, pools 60.
    sc.next_tx(PLAYER);
    let mut a = sc.take_shared<Arena<YETIF>>();
    let burn = coin::mint_for_testing<YETIF>(100, sc.ctx());
    let reward = coin::mint_for_testing<YETIF>(60, sc.ctx());
    arena::mint_agent(&mut a, b"Frost".to_string(), b"cold".to_string(), burn, reward, sc.ctx());
    assert!(arena::total_burned(&a) == 100);
    assert!(arena::reward_pool_value(&a) == 60);
    ts::return_shared(a);

    // Player trains strength: burns 50 more.
    sc.next_tx(PLAYER);
    let mut a = sc.take_shared<Arena<YETIF>>();
    let mut agent = sc.take_shared<Agent>();
    let burn = coin::mint_for_testing<YETIF>(50, sc.ctx());
    let reward = coin::mint_for_testing<YETIF>(30, sc.ctx());
    arena::train_agent(&mut a, &mut agent, 0, burn, reward, sc.ctx());
    let (s, c, h) = arena::agent_stats(&agent);
    assert!(s == 6 && c == 5 && h == 5);
    assert!(arena::total_burned(&a) == 150);
    assert!(arena::burned_by(&a, PLAYER) == 150);
    assert!(arena::reward_pool_value(&a) == 90);
    ts::return_shared(a);
    ts::return_shared(agent);
    sc.end();
}

#[test, expected_failure(abort_code = yeti_arena::arena::EBurnTooLow)]
fun burn_below_minimum_fails() {
    let mut sc = ts::begin(ADMIN);
    arena::init_for_testing(sc.ctx());
    sc.next_tx(ADMIN);
    let cap = sc.take_from_sender<AdminCap>();
    arena::create_arena<YETIF>(&cap, 100, 50, sc.ctx());
    sc.return_to_sender(cap);

    sc.next_tx(PLAYER);
    let mut a = sc.take_shared<Arena<YETIF>>();
    let burn = coin::mint_for_testing<YETIF>(99, sc.ctx());
    let reward = coin::mint_for_testing<YETIF>(10, sc.ctx());
    arena::mint_agent(&mut a, b"x".to_string(), b"y".to_string(), burn, reward, sc.ctx());
    abort 0
}
