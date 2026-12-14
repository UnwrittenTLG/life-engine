/* A C host, start to finish: create a world, live a life, read the sheet, take
 * a snapshot, and ask the Life Map what is reachable.
 *
 * Build it against the static library this repository produces:
 *   zig build
 *   cc -std=c99 -Iinclude sdk/c/example.c zig-out/lib/liblife.a -o example
 */
#include "life.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(void) {
  if ((life_abi_version() >> 16) != LIFE_ABI_MAJOR) {
    fprintf(stderr, "the engine's abi major does not match this header\n");
    return 1;
  }

  life_world_desc desc;
  memset(&desc, 0, sizeof desc);
  desc.seed = 20261214;

  life_world *world = NULL;
  if (life_world_create(&desc, &world) != LIFE_OK) return 1;

  life_birth_desc birth;
  memset(&birth, 0, sizeof birth);
  birth.region = 1;
  birth.household_income_cents = 280000;
  birth.synthesise_parents = 1;

  life_person person = LIFE_NOBODY;
  if (life_world_begin_life(world, &birth, &person) != LIFE_OK) return 1;

  /* Twenty five years, a day at a time, eating and sleeping along the way. */
  life_tick_report report;
  for (int day = 0; day < 365 * 25 && life_person_alive(world, person); day++) {
    life_action action;
    memset(&action, 0, sizeof action);
    action.kind = 0; /* sleep */
    life_person_act(world, person, &action);
    action.kind = 1; /* eat */
    life_person_act(world, person, &action);
    life_world_advance(world, 1440, &report);
  }

  life_sheet sheet;
  memset(&sheet, 0, sizeof sheet);
  life_person_sheet(world, person, &sheet);

  life_date date;
  memset(&date, 0, sizeof date);
  life_world_date(world, &date);

  printf("%s %s, %d, %s, in %d\n", life_given_name(sheet.given_name),
         life_family_name(sheet.family_name), sheet.age_years,
         life_stage_label(sheet.stage), date.year);

  life_money money;
  memset(&money, 0, sizeof money);
  life_person_money(world, person, &money);
  printf("  $%lld liquid, $%lld owed, credit %u\n",
         (long long)(money.liquid_cents / 100),
         (long long)(money.debt_cents / 100), money.credit_score);

  life_work work;
  memset(&work, 0, sizeof work);
  life_person_work(world, person, &work);
  printf("  %s, $%lld a month\n", life_occupation_title(work.occupation_id),
         (long long)(work.monthly_wage_cents / 100));

  life_education education;
  memset(&education, 0, sizeof education);
  life_person_education(world, person, &education);
  printf("  holds %s\n", life_credential_label(education.credential));

  /* What is reachable from here, with the honest cost of each route. */
  life_route routes[16];
  uint32_t count = life_world_life_map(world, person, routes, 16);
  for (uint32_t i = 0; i < count; i++) {
    printf("  -> %-32s %3u months", life_life_state_label(routes[i].destination),
           routes[i].total_months);
    if (routes[i].total_money_cents > 0)
      printf(", $%lld", (long long)(routes[i].total_money_cents / 100));
    printf("\n");
  }

  /* Who is permitted to be here, and what is available if they are not. */
  life_papers papers;
  memset(&papers, 0, sizeof papers);
  life_person_papers(world, person, &papers);
  printf("  standing %s, %s\n", life_status_label(papers.status),
         papers.may_work ? "may work" : "may not work");
  if (papers.precarious) {
    life_relief relief;
    memset(&relief, 0, sizeof relief);
    life_person_relief(world, person, &relief);
    for (uint8_t i = 0; i < relief.count; i++)
      printf("    relief: %-44s %4d bps\n", life_relief_label(relief.available[i]),
             relief.odds_bps[i]);
  }

  /* A save is bytes; the host owns the file. */
  size_t needed = 0;
  life_world_snapshot(world, NULL, 0, &needed);
  uint8_t *save = (uint8_t *)malloc(needed);
  size_t written = 0;
  life_world_snapshot(world, save, needed, &written);
  printf("  save is %zu bytes\n", written);

  free(save);
  life_world_destroy(world);
  return 0;
}
