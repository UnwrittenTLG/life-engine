/* Compiles against the shipped header and links the static library, which is
 * the only real proof that life.h and the engine agree. Lives one short life
 * entirely through the C surface. */
#include "life.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures = 0;

static void check(int ok, const char *what) {
  if (!ok) {
    printf("  FAIL %s\n", what);
    failures++;
  }
}

int main(void) {
  printf("c abi smoke\n");

  uint32_t version = life_abi_version();
  check((version >> 16) == LIFE_ABI_MAJOR, "the major matches the header");

  uint32_t structs = life_abi_struct_count();
  check(structs > 0, "the struct table is populated");
  for (uint32_t i = 0; i < structs; i++) {
    check(life_abi_struct_name(i) != NULL, "every struct has a name");
    check(life_abi_struct_bytes(i) > 0, "every struct has a size");
  }

  /* The host's own view of each struct has to be the engine's view. */
  check(life_abi_struct_bytes(0) == sizeof(life_world_desc), "life_world_desc size agrees");
  check(life_abi_struct_bytes(1) == sizeof(life_birth_desc), "life_birth_desc size agrees");
  check(life_abi_struct_bytes(2) == sizeof(life_tick_report), "life_tick_report size agrees");
  check(life_abi_struct_bytes(3) == sizeof(life_sheet), "life_sheet size agrees");
  check(life_abi_struct_bytes(4) == sizeof(life_action), "life_action size agrees");
  check(life_abi_struct_bytes(5) == sizeof(life_event), "life_event size agrees");
  check(life_abi_struct_bytes(6) == sizeof(life_summary), "life_summary size agrees");
  check(life_abi_struct_bytes(7) == sizeof(life_relationship), "life_relationship size agrees");
  check(life_abi_struct_bytes(8) == sizeof(life_household), "life_household size agrees");
  check(life_abi_struct_bytes(9) == sizeof(life_decision), "life_decision size agrees");
  check(life_abi_struct_bytes(10) == sizeof(life_record), "life_record size agrees");
  check(life_abi_struct_bytes(11) == sizeof(life_date), "life_date size agrees");

  life_world_desc desc;
  memset(&desc, 0, sizeof desc);
  desc.seed = 1861;
  desc.people = 128;
  desc.edges = 2048;
  desc.episodes = 4096;
  desc.households = 32;
  desc.timeline = 8192;
  desc.events = 64;
  desc.input_log = 512;
  desc.max_degree = 64;
  desc.episodes_per_person = 48;
  desc.step_budget_ns = 2000000;

  life_world *world = NULL;
  check(life_world_create(&desc, &world) == LIFE_OK, "a world is created");
  if (world == NULL) {
    printf("c abi smoke: no world, %d failures\n", failures + 1);
    return 1;
  }

  life_birth_desc birth;
  memset(&birth, 0, sizeof birth);
  birth.region = 1;
  birth.household_income_cents = 280000;
  birth.synthesise_parents = 1;

  life_person person = LIFE_NOBODY;
  check(life_world_begin_life(world, &birth, &person) == LIFE_OK, "a life begins");
  check(person != LIFE_NOBODY, "the person is not nobody");
  check(life_person_alive(world, person), "the person is alive");

  life_tick_report report;
  memset(&report, 0, sizeof report);
  for (int day = 0; day < 365 * 20 && life_person_alive(world, person); day++) {
    check(life_world_advance(world, 1440, &report) == LIFE_OK, "a day advances");
    life_action action;
    memset(&action, 0, sizeof action);
    action.kind = 1; /* eat */
    life_person_act(world, person, &action);
  }

  life_sheet sheet;
  memset(&sheet, 0, sizeof sheet);
  check(life_person_sheet(world, person, &sheet) == LIFE_OK, "the sheet reads");
  check(sheet.age_years >= 18, "the person aged twenty years");
  check(sheet.needs[0] >= 0 && sheet.needs[0] <= LIFE_FIXED_ONE, "needs are in the unit interval");
  check(strlen(life_stage_label(sheet.stage)) > 0, "the stage has a label");
  check(strlen(life_given_name(sheet.given_name)) > 0, "the person has a name");

  life_date date;
  memset(&date, 0, sizeof date);
  check(life_world_date(world, &date) == LIFE_OK, "the date reads");
  check(date.year >= 2045, "the calendar moved twenty years");

  life_household house;
  memset(&house, 0, sizeof house);
  check(life_person_household(world, person, &house) == LIFE_OK, "the household reads");
  check(house.member_count >= 1, "the household has members");

  /* Size the save, take it, restore it, and prove the two agree. */
  size_t needed = 0;
  check(life_world_snapshot(world, NULL, 0, &needed) == LIFE_AGAIN, "a null buffer sizes the save");
  check(needed > 0, "the save has a size");

  uint8_t *buffer = (uint8_t *)malloc(needed);
  size_t written = 0;
  check(life_world_snapshot(world, buffer, needed, &written) == LIFE_OK, "the save is written");
  check(written == needed, "the save is the size it said");

  life_world *restored = NULL;
  check(life_world_restore(buffer, written, &restored) == LIFE_OK, "the save restores");

  uint64_t first = 0, second = 0;
  check(life_world_hash(world, &first) == LIFE_OK, "the world digests");
  check(life_world_hash(restored, &second) == LIFE_OK, "the restored world digests");
  check(first == second, "a round trip is the same world");

  /* Everything the lived simulation now carries, read across the boundary. */
  life_money money;
  memset(&money, 0, sizeof money);
  check(life_person_money(world, person, &money) == LIFE_OK, "the money reads");
  check(money.credit_score >= 300 && money.credit_score <= 850, "the credit score is in range");
  check(strlen(life_account_label(0)) > 0, "a budget category has a label");

  life_work work;
  memset(&work, 0, sizeof work);
  check(life_person_work(world, person, &work) == LIFE_OK, "the work reads");
  check(strlen(life_occupation_title(work.occupation_id)) > 0, "an occupation has a title");

  life_education education;
  memset(&education, 0, sizeof education);
  check(life_person_education(world, person, &education) == LIFE_OK, "the education reads");
  check(strlen(life_credential_label(education.credential)) > 0, "a credential has a label");

  life_health health;
  memset(&health, 0, sizeof health);
  check(life_person_health(world, person, &health) == LIFE_OK, "the health reads");
  check(health.mood >= 0 && health.mood <= LIFE_FIXED_ONE, "mood is in the unit interval");
  check(strlen(life_condition_label(1)) > 0, "a condition has a label");

  life_hardship hardship;
  memset(&hardship, 0, sizeof hardship);
  check(life_person_hardship(world, person, &hardship) == LIFE_OK, "the hardship reads");
  /* The guarantee, asserted from a host: if somebody is in a hardship, the
   * engine hands back at least one way out of it. */
  if (hardship.hardship != 0) {
    check(hardship.exit_count >= 1, "a hardship always carries a way out");
    for (uint8_t i = 0; i < hardship.exit_count; i++) {
      check(strlen(life_exit_label(hardship.exits[i])) > 0, "every exit has a label");
    }
  }
  check(strlen(life_hardship_label(1)) > 0, "a hardship has a label");

  /* Who they are with, who they are responsible for, and what people have
   * heard, all read across the boundary. */
  life_family family;
  memset(&family, 0, sizeof family);
  check(life_person_family(world, person, &family) == LIFE_OK, "the family reads");
  check(strlen(life_marital_label(family.status)) > 0, "a marital status has a label");
  check(strlen(life_custody_label(family.custody)) > 0, "a custody shape has a label");
  check(strlen(life_grounds_label(family.grounds)) > 0, "grounds have a label");
  check(strlen(life_meeting_label(family.met_at)) > 0, "where they met has a label");
  check(family.children_total >= family.children_under_eighteen, "children add up");

  life_placement placement;
  memset(&placement, 0, sizeof placement);
  check(life_person_placement(world, person, &placement) == LIFE_OK, "the placement reads");
  check(strlen(life_placement_label(placement.kind)) > 0, "a placement has a label");
  check(strlen(life_care_reason_label(placement.reason)) > 0, "a reason has a label");
  /* The outlook is a probability, never a verdict. */
  check(placement.homeless_within_a_year_bps > 0 && placement.homeless_within_a_year_bps < 10000,
        "the aging out outlook is a probability");
  check(placement.support_count >= 5, "somebody leaving care always has something to reach for");
  for (uint8_t i = 0; i < placement.support_count; i++) {
    check(strlen(life_care_support_label(placement.supports[i])) > 0, "every support has a label");
  }

  life_standing standing;
  memset(&standing, 0, sizeof standing);
  check(life_person_standing(world, person, &standing) == LIFE_OK, "the standing reads");
  for (int i = 0; i < 8; i++) {
    check(standing.value[i] >= 0 && standing.value[i] <= LIFE_FIXED_ONE, "a standing is in the unit interval");
    check(strlen(life_circle_label((uint8_t)i)) > 0, "every circle has a label");
  }
  check(standing.dating_pool > 0, "a dating pool is never nothing");
  check(strlen(life_chore_label(0)) > 0, "a chore has a label");
  check(strlen(life_parenthood_label(0)) > 0, "a parenthood path has a label");

  life_route routes[32];
  uint32_t route_count = life_world_life_map(world, person, routes, 32);
  check(route_count > 0, "the life map offers a route");
  for (uint32_t i = 0; i < route_count; i++) {
    check(routes[i].step_count >= 1, "every route has a step");
    check(strlen(life_life_state_label(routes[i].destination)) > 0, "every destination has a label");
  }

  life_topic topics[8];
  uint32_t topic_count = life_person_topics(world, person, person, 0, topics, 8);
  check(topic_count == 0, "nobody talks to themselves");

  life_event events[32];
  uint32_t dropped = 0;
  life_world_drain_events(world, events, 32, &dropped);

  /* A null handle is refused rather than crashed on. */
  check(life_person_sheet(NULL, person, &sheet) == LIFE_INVALID, "a null world is refused");
  check(life_person_alive(NULL, person) == false, "a null world is not alive");
  check(life_person_sheet(world, 999999, &sheet) == LIFE_NOT_FOUND, "a stale person is not found");

  /* What If, across the boundary: a branch is a world of its own. */
  life_world_record_decision(world, person, 0, (const uint32_t[]){10, 20}, 2, 99);
  life_world *branched = NULL;
  uint64_t branch_tick = life_world_now(world);
  (void)branch_tick;
  {
    uint32_t count = life_world_timeline_count(world);
    life_record entry;
    uint64_t decision_tick = 0;
    for (uint32_t i = 0; i < count; i++) {
      if (life_world_timeline_at(world, i, &entry) == LIFE_OK && entry.kind == 28) {
        decision_tick = entry.tick;
      }
    }
    check(decision_tick > 0, "a decision is on the record");
    check(life_world_branch(world, person, decision_tick, 1, 2, &branched) == LIFE_OK, "the world branches");
    if (branched != NULL) {
      uint64_t original_hash = 0, branch_hash = 0;
      life_world_hash(world, &original_hash);
      life_world_hash(branched, &branch_hash);
      check(original_hash != branch_hash, "a branch is a different life");
      life_world_destroy(branched);
    }
  }

  life_world_destroy(restored);
  life_world_destroy(world);
  life_world_destroy(NULL);
  free(buffer);

  if (life_leak_check()) {
    printf("  FAIL the engine leaked\n");
    failures++;
  }

  printf("c abi smoke: %d failures\n", failures);
  return failures == 0 ? 0 : 1;
}
