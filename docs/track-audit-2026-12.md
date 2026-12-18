# Track audit, December 2026 (T382)

An audit of the Amplitude Tech Screen track and the Concepts track, so that
every drill fits its track and its prompt makes sense on first read. It
started when "Finish: first position of a target" turned up mid-study and
made no sense; that step was removed in 892ad19, and this audit looked for
anything else like it.

**What the Amplitude screen needs.** 60 minutes, your own IDE, Node with plain
JS. Reported questions: Snake (the game's step function), employee tree rules
and manager cycles, a schema validator, JSON.stringify, dictionary encoding
(`"USA,USA,Mexico"` -> `"USA,Mexico:0,0,1"` and back), and swapping the k-th
node from the end with the head of a linked list. Event-log processing (count
per user, dedupe by `insert_id`, sessions by inactivity gap) is a likely guess.
A drill fits when it practises one of these. Concepts steps were judged against
their own concept's summary line instead, as that track is general practice.

**What a clear prompt has.** It names the function, says what goes in and what
comes out, and gives one concrete example (input -> output), with no
unexplained terms.

**Order.** Browse order and the order "add all" (`A`) introduces new cards are
both catalogue order: `problems.refs_in` walks `amplitude.category()` group by
group and drill by drill (`problems.gleam`, `domain/queue.gleam`). So the
order of `groups()` in `amplitude.gleam` is the order the user sees and
studies. `test/gleamdrill/amplitude_test.gleam` pins it.

Counts: 7 cut, 65 prompts rewritten (40 Amplitude, 25 Concepts), every one of
the 45 Amplitude drills moved into a new group, 3 Concepts steps moved, 6
prompts kept as they were.

## Cut

All from the Amplitude track; their starters, solutions, harnesses and notes
are deleted.

| Drill | Reason |
|---|---|
| `amp6_feature_gate` | A guess at the Statsig team's domain; nothing reported asks for it. |
| `amp8_snake_turn` | Maps keyboard keys to directions, a UI concern, not the step function. The reverse-turn rule it also covered is in `amp25`, `csn02` and `amp1`. Also removed from the Snake concept (now 7 steps). |
| `amp26_key_to_dir` | The warm-up for `amp8`'s key mapping. |
| `amp12_snake_render` | Drawing the board is not part of the step function. |
| `amp32_empty_board` | The warm-up for `amp12`'s board. |
| `amp33_rows_map_join` | The warm-up for `amp12`'s board. |
| `amp35_is_move_includes` | Validates move characters; no Snake question gets invalid moves. |

## Rewritten

### Amplitude Tech Screen

Nothing these drills ask for changed, so no starter, solution or harness
changed. One note (`amp25_opposite`) lost its pointer to the cut `amp8`.

| Drill | Reason |
|---|---|
| `amp36_split_empty` | Now opens the track, so it says it is the first piece of dictionary encoding; added an example. |
| `amp37_first_seen_map` | Explained what the numbers are; added an example. |
| `amp40_join_commas` | Said what it is for and what it returns; added an example. |
| `amp38_split_first_colon` | Said it is the first step of decoding; added an example. |
| `amp39_map_number` | Added an example, and showed the `parseInt` trap instead of only naming it. |
| `amp44_filter_type` | Showed what an event looks like; added an example. |
| `amp45_count_map` | Showed what an event looks like; explained why `?? 0` is needed; added an example. |
| `amp46_map_pairs` | Said why pairs are wanted (to sort them); added an example. |
| `amp47_sort_tie_break` | Stated input and output in words before the comparator; added an example. |
| `amp49_seen_set` | Explained what `insert_id` is for; added an example. |
| `amp48_to_sorted` | Stated the output first; added an example. |
| `amp50_group_by_user` | Said how `Map.groupBy` works instead of only naming it; added an example. |
| `amp51_time_gaps` | Added an example; reworded why `i` is the previous index. |
| `amp52_split_runs` | Defined "run" and the exact-gap rule; added an example. |
| `amp42_list_to_array` | Explained what a linked list node is and that `null` is the empty list; added an example. |
| `amp41_build_list` | Said what it is for; explained why `reduceRight`; added an example. |
| `amp43_kth_from_end` | Defined k (1 is the last node); added an example. |
| `amp18_snake_delta` | Explained the board, `DELTA` and what `step` returns; added an example. |
| `amp19_snake_in_bounds` | Added an example. |
| `amp7_snake_next_head` | Added an example for each helper. |
| `amp27_grow_spread` | Said what a snake array is; added an example. |
| `amp28_drop_tail` | Said when the tail goes; added an example. |
| `amp30_next_food_slice` | Explained the food queue; added an example. |
| `amp31_with_dir_spread` | Showed what a game is; added an example that shows a field the starter drops. |
| `amp9_snake_move` | Named the `status` values; added an example. |
| `amp20_same_point` | Added an example. |
| `amp21_on_snake_some` | Stated input and output; added an example. |
| `amp29_tail_at` | Defined the tail; added an example. |
| `amp22_point_key` | Said why cells need string keys at all; added an example; explained why the comma matters. |
| `amp23_occupied_set` | Added an example. |
| `amp24_cell_free_has` | Added an example. |
| `amp10_snake_bite` | Added an example. |
| `amp25_opposite` | Said why reversing matters; added an example. |
| `amp34_moves_for_of` | Explained the U/D/L/R letters; added an example. |
| `amp11_snake_scores` | Added the worked example the harness already uses. |
| `amp1_snake` | Named the starting `status` (`"playing"`); added an example. |
| `amp3_employee_tree` | Added an example. |
| `amp4_employee_cycle` | Added a full input -> output example. |
| `amp2_schema_validator` | Said what `$` means; added an example. |
| `amp5_stringify` | Explained "lone surrogate" and "circular reference"; added an example. |

### Concepts

| Step | Reason |
|---|---|
| `cll02_finish_merge_lists` | Explained the dummy node; added an example. |
| `cll03_fix_remove_nth` | Explained the dummy node; added an example. |
| `cll04_fix_cycle_check` | Stated the input; added an example of each answer. |
| `cbs01_fix_never_ends` | Added an example. |
| `cbs02_fix_misses_last` | Replaced "not yet ruled out" with plain words; added an example. |
| `cbs04_fix_insert_position` | Added examples, one past the end. |
| `cbs05_finish_min_rotated` | Explained "rotated" and "the drop"; gave the output of the example. |
| `cbs06_fix_search_rotated` | Explained "rotated"; added an example. |
| `cbs07_finish_koko` | Explained what searching over speeds means; added an example. |
| `ctr01_fix_invert_tree` | Explained how trees are written in the tests; added an example. |
| `ctr02_fix_max_depth` | Defined leaf and empty tree; replaced "full trees"; added an example. |
| `ctr03_finish_depth_by_levels` | Added an example. |
| `ctr04_fix_same_tree` | Added examples. |
| `ctr05_finish_level_order` | Gave the input of the example, not only its output. |
| `ctr06_fix_validate_bst` | Added an example of each answer, with why the second fails. |
| `ctr07_finish_lca_bst` | Defined a binary search tree on the spot; added an example. |
| `csn01_fix_move_mutates` | Added an example. |
| `csn02_fix_step_reverse` | Said where the starting heading comes from; added an example. |
| `csn03_finish_step_bite` | Added an example; spelled out the eating case. |
| `cty01_finish_reports_map` | Added an example. |
| `cty02_fix_self_manager` | Added an example. |
| `cty03_finish_headcount` | Added an example. |
| `crv01_finish_type_of` | Added an example. |
| `crv02_fix_count_leaves` | Pointed at the helper in the file instead of "the step before"; added an example. |
| `crv03_finish_stringify_arrays` | Dropped "objects come in a later step", which no step delivers; added an example. |

## Moved

### Amplitude Tech Screen

The old groups (Reported, Snake pieces, Domain guesses, Event logs) are gone.
There is now one group per question, in the order to study them, and inside
each group the warm-ups come before the question they build to. The first
drill is the first piece of dictionary encoding.

Group and title together name a card, so cards queued under the old groups no
longer match a drill: re-queue the track with `A`.

| New # | Drill | Now in | Was (# · group) |
|---|---|---|---|
| 1 | `amp36_split_empty` | Dictionary encoding | 6 · Reported |
| 2 | `amp37_first_seen_map` | Dictionary encoding | 7 · Reported |
| 3 | `amp40_join_commas` | Dictionary encoding | 10 · Reported |
| 4 | `amp38_split_first_colon` | Dictionary encoding | 8 · Reported |
| 5 | `amp39_map_number` | Dictionary encoding | 9 · Reported |
| 6 | `amp13_dictionary_encoding` | Dictionary encoding | 14 · Reported |
| 7 | `amp44_filter_type` | Counting events | 41 · Event logs |
| 8 | `amp45_count_map` | Counting events | 42 · Event logs |
| 9 | `amp46_map_pairs` | Counting events | 43 · Event logs |
| 10 | `amp47_sort_tie_break` | Counting events | 44 · Event logs |
| 11 | `amp15_events_per_user` | Counting events | 50 · Event logs |
| 12 | `amp49_seen_set` | Dedupe, sort, group and sessions | 46 · Event logs |
| 13 | `amp16_dedupe_events` | Dedupe, sort, group and sessions | 51 · Event logs |
| 14 | `amp48_to_sorted` | Dedupe, sort, group and sessions | 45 · Event logs |
| 15 | `amp50_group_by_user` | Dedupe, sort, group and sessions | 47 · Event logs |
| 16 | `amp51_time_gaps` | Dedupe, sort, group and sessions | 48 · Event logs |
| 17 | `amp52_split_runs` | Dedupe, sort, group and sessions | 49 · Event logs |
| 18 | `amp17_sessions` | Dedupe, sort, group and sessions | 52 · Event logs |
| 19 | `amp42_list_to_array` | Linked lists | 12 · Reported |
| 20 | `amp41_build_list` | Linked lists | 11 · Reported |
| 21 | `amp43_kth_from_end` | Linked lists | 13 · Reported |
| 22 | `amp14_swap_kth_head` | Linked lists | 15 · Reported |
| 23 | `amp18_snake_delta` | Snake | 16 · Snake pieces |
| 24 | `amp19_snake_in_bounds` | Snake | 17 · Snake pieces |
| 25 | `amp7_snake_next_head` | Snake | 34 · Snake pieces |
| 26 | `amp27_grow_spread` | Snake | 25 · Snake pieces |
| 27 | `amp28_drop_tail` | Snake | 26 · Snake pieces |
| 28 | `amp30_next_food_slice` | Snake | 28 · Snake pieces |
| 29 | `amp31_with_dir_spread` | Snake | 29 · Snake pieces |
| 30 | `amp9_snake_move` | Snake | 36 · Snake pieces |
| 31 | `amp20_same_point` | Snake | 18 · Snake pieces |
| 32 | `amp21_on_snake_some` | Snake | 19 · Snake pieces |
| 33 | `amp29_tail_at` | Snake | 27 · Snake pieces |
| 34 | `amp22_point_key` | Snake | 20 · Snake pieces |
| 35 | `amp23_occupied_set` | Snake | 21 · Snake pieces |
| 36 | `amp24_cell_free_has` | Snake | 22 · Snake pieces |
| 37 | `amp10_snake_bite` | Snake | 37 · Snake pieces |
| 38 | `amp25_opposite` | Snake | 23 · Snake pieces |
| 39 | `amp34_moves_for_of` | Snake | 32 · Snake pieces |
| 40 | `amp11_snake_scores` | Snake | 38 · Snake pieces |
| 41 | `amp1_snake` | Snake | 1 · Reported |
| 42 | `amp3_employee_tree` | Employee tree | 3 · Reported |
| 43 | `amp4_employee_cycle` | Employee tree | 4 · Reported |
| 44 | `amp2_schema_validator` | Schema validator and stringify | 2 · Reported |
| 45 | `amp5_stringify` | Schema validator and stringify | 5 · Reported |

### Concepts

| Concept | Change | Reason |
|---|---|---|
| Tree traversal | `ctr02_fix_max_depth` moved first, ahead of `ctr01_fix_invert_tree` | Fixing a base case is the gentler way in. |
| Dictionary encoding | `amp40_join_commas` moved up to third | Same order as the track: the encode pieces, then the decode pieces. |
| Dedupe, sort and group | `amp48_to_sorted` moved after `amp16_dedupe_events`; summary reworded to match | Same order as the track: dedupe first. |

## Checked and kept as-is

Amplitude Tech Screen: `amp13_dictionary_encoding`, `amp14_swap_kth_head`,
`amp15_events_per_user`, `amp16_dedupe_events`, `amp17_sessions`.

Concepts: `cll01_fix_reverse_list`.

Every concept's first step was checked as an entry point. All but Tree
traversal's were already gentle and on topic: `amp36_split_empty`,
`amp44_filter_type`, `amp49_seen_set`, `amp42_list_to_array`,
`amp7_snake_next_head`, `cty01_finish_reports_map`, `crv01_finish_type_of`,
`cbs01_fix_never_ends`.
