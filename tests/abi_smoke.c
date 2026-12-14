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

  life_event events[32];
  uint32_t dropped = 0;
  life_world_drain_events(world, events, 32, &dropped);

  /* A null handle is refused rather than crashed on. */
  check(life_person_sheet(NULL, person, &sheet) == LIFE_INVALID, "a null world is refused");
  check(life_person_alive(NULL, person) == false, "a null world is not alive");
  check(life_person_sheet(world, 999999, &sheet) == LIFE_NOT_FOUND, "a stale person is not found");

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
