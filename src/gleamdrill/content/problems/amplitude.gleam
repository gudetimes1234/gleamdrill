//// Amplitude Tech Screen: TypeScript drills for one interview (tsk T252,
//// T382), written for studying locally with `make dev`. The screen is about
//// sixty minutes in your own editor, often "fix and finish" a small program,
//// graded on edge cases and clean code. Snake, the schema validator, the
//// employee tree and its cycle follow-up, stringify, dictionary encoding and
//// the linked-list swap are questions candidates report; the feature gate is
//// a guess at the Statsig team's domain. The Snake pieces split the Snake
//// question into small drills, and the event-log drills practise the kind of
//// data Amplitude's product works on. One-minute drills that each teach one
//// JavaScript idiom (`some`, `slice(0, -1)`, `toSorted`, ...), checked by
//// `style:` cases, come just before the full questions they build up to.
//// The newer drills' starters and solutions are plain JavaScript, which runs
//// unchanged as TypeScript.
////
//// The sources are ordinary TypeScript drills (drills/ts, stems `amp*`), so
//// `make verify` runs every solution, and Snake's buggy starter lives in
//// drills/ts/starters/. Prompts are trusted HTML written here.

import gleam/list
import gleam/option.{Some}
import gleam/result
import gleamdrill/content/problem.{
  type Category, type Difficulty, Category, Easy, Hard, Medium, Problem,
  Solution, Subcategory, TypeScript,
}
import gleamdrill/content/problems/generated/approaches
import gleamdrill/content/problems/generated/embedded_ts

pub const name = "Amplitude Tech Screen"

type Drill {
  Drill(title: String, stem: String, difficulty: Difficulty, prompt: String)
}

fn groups() -> List(#(String, List(Drill))) {
  [
    #("Reported", [
      Drill(
        "Snake",
        "amp1_snake",
        Medium,
        "<p><strong>Fix and finish.</strong> The starter is a snake game written in a hurry: it runs, and some of it is wrong. Run it, read what fails, then fix the bugs and finish the TODO.</p>
<p><code>createGame(width, height, snake, food)</code> starts a game. <code>snake</code> is a list of <code>[x, y]</code> cells, head first; row 0 is the top. The starting heading comes from the head and the cell behind it (a one-cell snake heads right). <code>food</code> is a queue: <code>food[0]</code> is on the board, the rest appear one at a time as each is eaten.</p>
<p><code>step(game, dir)</code> returns the next state and never changes the game it is given:</p>
<ul>
<li>A turn straight back the way the snake is heading is ignored; it keeps going.</li>
<li>Leaving the board, or running into its own body, sets <code>status</code> to <code>\"dead\"</code> and leaves the snake where it was. A dead game stays dead.</li>
<li>Moving onto <code>food[0]</code> eats it: the snake grows by exactly one and the queue moves on. With the queue empty the game simply continues.</li>
<li>The tail moves away on the same tick, so chasing your own tail is legal.</li>
</ul>",
      ),
      Drill(
        "Schema Validator",
        "amp2_schema_validator",
        Medium,
        "<p>Write <code>validate(value, schema)</code>. It returns every error as <code>{ path, reason }</code>, or <code>[]</code> when the value matches.</p>
<p>A schema has a <code>type</code>: <code>\"string\"</code>, <code>\"number\"</code>, <code>\"boolean\"</code>, <code>\"array\"</code> (with <code>items</code>, the schema of every element) or <code>\"object\"</code> (with <code>properties</code>, a schema per field). A field is required unless its schema says <code>optional: true</code>.</p>
<ul>
<li><code>\"missing\"</code>: a required field is absent (or <code>undefined</code>).</li>
<li><code>\"wrong type\"</code>: the value is not of the schema's type. <code>null</code> and arrays are not objects. Do not look inside a value of the wrong type.</li>
<li><code>\"unexpected field\"</code>: the object has a field the schema does not declare.</li>
</ul>
<p>Paths start at <code>$</code>: <code>$.address.zip</code>, <code>$.tags[2]</code>, <code>$[1].id</code>. Errors may come back in any order.</p>",
      ),
      Drill(
        "Employee Tree Rules",
        "amp3_employee_tree",
        Medium,
        "<p>An org chart is a tree of employees: <code>{ id, name, salary, reports }</code>, where <code>reports</code> is the list of their direct reports. Write <code>validateTree(root)</code> returning every rule broken, anywhere in the tree, as <code>{ path, rule }</code>. The path is the ids from the root down, joined with <code>/</code>: <code>ceo/cto/ann</code>.</p>
<ul>
<li><code>\"missing name\"</code>: the name is empty or only spaces.</li>
<li><code>\"not paid less than manager\"</code>: salary is not below their direct manager's.</li>
<li><code>\"too many reports\"</code>: more than <code>MAX_REPORTS</code> (3) direct reports.</li>
<li><code>\"duplicate id\"</code>: the id appears more than once in the tree. Flag every copy.</li>
</ul>
<p>An employee can break several rules. Violations may come back in any order.</p>",
      ),
      Drill(
        "Employee Manager Cycle",
        "amp4_employee_cycle",
        Medium,
        "<p>The follow-up to the tree: the same company as a flat list of <code>{ id, managerId }</code> rows, where a bad import may have created a loop. <code>managerId</code> is <code>null</code> at the top, and a <code>managerId</code> naming nobody also counts as the top.</p>
<p>Write <code>findCycle(rows)</code>. Walk up from each employee in list order; return the first cycle found as the ids around it in walking order, closed by repeating the first: <code>[\"b\", \"c\", \"b\"]</code> for b &rarr; c &rarr; b, <code>[\"a\", \"a\"]</code> for someone who manages themselves. The employees leading into a loop are not part of it. Return <code>null</code> when there is no cycle.</p>",
      ),
      Drill(
        "JSON.stringify",
        "amp5_stringify",
        Hard,
        "<p>Reimplement <code>JSON.stringify(value)</code>, one-argument form, without calling it. The harness checks your output against the real one.</p>
<ul>
<li>Strings: escape <code>\"</code> and <code>\\</code>, use <code>\\n</code> <code>\\t</code> <code>\\r</code> <code>\\b</code> <code>\\f</code>, write other characters below U+0020 as <code>\\u00XX</code>, and escape a lone surrogate. Other unicode passes through.</li>
<li>Numbers: <code>NaN</code> and the infinities become <code>null</code>.</li>
<li><code>undefined</code>, functions and symbols are dropped from objects and become <code>null</code> in arrays; at the top level the result is <code>undefined</code>.</li>
<li>A value with a <code>toJSON</code> method is replaced by what it returns, called with the key (<code>\"\"</code> at the top, the index as a string in an array). That is how a <code>Date</code> becomes a string.</li>
<li>A circular reference throws a <code>TypeError</code>, as does a BigInt. The same object appearing twice is not circular.</li>
</ul>",
      ),
      Drill(
        "split(\",\") · the empty-input trap",
        "amp36_split_empty",
        Easy,
        "<p>Write <code>words(input)</code>: the comma-separated words, with <code>[]</code> for an empty input. <code>\"\".split(\",\")</code> is <code>[\"\"]</code>, one empty word, so check for <code>\"\"</code> first.</p>",
      ),
      Drill(
        "Map · word to index, first seen first",
        "amp37_first_seen_map",
        Easy,
        "<p>Write <code>indexWords(words)</code>: a <code>Map</code> from each distinct word to its 0-based index, in the order words first appear. <code>index.size</code> is the next free index.</p>",
      ),
      Drill(
        "indexOf + slice · split at the first colon",
        "amp38_split_first_colon",
        Easy,
        "<p>Write <code>splitAtColon(text)</code> with <code>indexOf</code> and <code>slice</code>: the parts before and after the first <code>:</code>, and <code>[text, \"\"]</code> when there is none.</p>",
      ),
      Drill(
        "map(Number) · strings to numbers",
        "amp39_map_number",
        Easy,
        "<p>Rewrite <code>toNumbers(parts)</code> with <code>map(Number)</code>. Not <code>map(parseInt)</code>: map passes the index as a second argument, and <code>parseInt</code> reads it as the base.</p>",
      ),
      Drill(
        "join(\",\") · numbers to a string",
        "amp40_join_commas",
        Easy,
        "<p>Rewrite <code>joinIndices(nums)</code> with <code>join(\",\")</code>. No loop and no comma bookkeeping.</p>",
      ),
      Drill(
        "reduceRight · build a linked list",
        "amp41_build_list",
        Easy,
        "<p>Write <code>buildList(vals)</code> with <code>reduceRight</code>: nodes <code>{ val, next }</code> in order, starting from <code>null</code> at the end. <code>[]</code> gives <code>null</code>.</p>",
      ),
      Drill(
        "while · walk a linked list",
        "amp42_list_to_array",
        Easy,
        "<p>Write <code>toArray(head)</code> with a <code>while</code> loop: step <code>node = node.next</code> until <code>null</code>, collecting each <code>val</code>.</p>",
      ),
      Drill(
        "Two pointers · kth node from the end",
        "amp43_kth_from_end",
        Medium,
        "<p>Write <code>kthFromEnd(head, k)</code> with two pointers: move <code>ahead</code> <code>k</code> nodes, then move both until <code>ahead</code> is <code>null</code>. Return the node <code>behind</code> is on. <code>1 &lt;= k &lt;= n</code>.</p>",
      ),
      Drill(
        "Dictionary Encoding",
        "amp13_dictionary_encoding",
        Easy,
        "<p>The input is a string of words separated by commas, such as <code>\"USA,USA,USA,USA,Mexico,Canada,Mexico,Mexico,Mexico\"</code>. Every word is non-empty and contains no comma or colon.</p>
<p>Write <code>encode(input)</code>: build a dictionary of the unique words in the order they first appear, replace each word with its 0-based index in that dictionary, and return <code>dictionary_part:index_part</code>, which is the dictionary joined by commas, a colon, then the indices joined by commas.</p>
<p>Write <code>decode(compressed)</code>: given only that string, rebuild the original input exactly.</p>
<ul>
<li><code>encode(\"USA,USA,USA,USA,Mexico,Canada,Mexico,Mexico,Mexico\")</code> returns <code>\"USA,Mexico,Canada:0,0,0,0,1,2,1,1,1\"</code></li>
<li><code>decode(\"USA,Mexico,Canada:0,0,0,0,1,2,1,1,1\")</code> returns the original string</li>
<li>An empty input encodes to <code>\"\"</code>, and <code>\"\"</code> decodes to <code>\"\"</code></li>
</ul>",
      ),
      Drill(
        "Swap Kth From End With Head",
        "amp14_swap_kth_head",
        Medium,
        "<p>You are given the <code>head</code> of a singly linked list of nodes shaped <code>{ val, next }</code>, and an integer <code>k</code> with <code>1 &lt;= k &lt;= n</code>. Write <code>swapKthWithHead(head, k)</code>: swap the <code>k</code>-th node from the end with the head node, and return the new head.</p>
<ul>
<li>Move the nodes by relinking <code>next</code> pointers. Do not swap the values.</li>
<li>Use O(1) extra memory.</li>
<li>If <code>k == n</code>, the target is the head: return the list unchanged.</li>
</ul>
<p>For the list <code>1 -&gt; 2 -&gt; 3 -&gt; 4 -&gt; 5 -&gt; 6</code>:</p>
<ul>
<li><code>k = 1</code> gives <code>6, 2, 3, 4, 5, 1</code></li>
<li><code>k = 2</code> gives <code>5, 2, 3, 4, 1, 6</code></li>
<li><code>k = 5</code> gives <code>2, 1, 3, 4, 5, 6</code></li>
</ul>",
      ),
    ]),
    #("Snake pieces", [
      Drill(
        "Destructuring · const [dx, dy] = DELTA[dir]",
        "amp18_snake_delta",
        Easy,
        "<p>Rewrite <code>step(head, dir)</code> with array destructuring: <code>const [dx, dy] = DELTA[dir]</code>. No <code>DELTA[dir][0]</code>.</p>",
      ),
      Drill(
        "Bounds · >= 0 and < width",
        "amp19_snake_in_bounds",
        Easy,
        "<p>Write <code>inBounds([x, y], width, height)</code> with <code>&gt;=</code> and <code>&lt;</code>: true when <code>0 &lt;= x &lt; width</code> and <code>0 &lt;= y &lt; height</code>. No <code>width - 1</code>.</p>",
      ),
      Drill(
        "Element compare · arrays are never ===",
        "amp20_same_point",
        Easy,
        "<p>Write <code>samePoint(a, b)</code> for two <code>[x, y]</code> points by comparing their elements. <code>a === b</code> asks whether they are the same array, so <code>[1, 2] === [1, 2]</code> is false.</p>",
      ),
      Drill(
        "some · is the point on the snake?",
        "amp21_on_snake_some",
        Easy,
        "<p>Rewrite <code>onSnake(snake, point)</code> with <code>some</code>: true when any cell equals <code>point</code>. No <code>for</code> loop.</p>",
      ),
      Drill(
        "Template literal · pointKey([x, y])",
        "amp22_point_key",
        Easy,
        "<p>Write <code>pointKey([x, y])</code> with a template literal: <code>[3, 4]</code> gives <code>\"3,4\"</code>. No <code>+</code>.</p>",
      ),
      Drill(
        "new Set · the occupied cells",
        "amp23_occupied_set",
        Easy,
        "<p>Write <code>occupied(snake)</code> as one <code>new Set(...)</code> of <code>\"x,y\"</code> keys, one per cell: pass <code>snake.map(...)</code> straight to the constructor.</p>",
      ),
      Drill(
        "Set.has · is the cell free?",
        "amp24_cell_free_has",
        Easy,
        "<p>Write <code>isFree(occupied, [x, y])</code> with <code>has</code>: <code>occupied</code> is a Set of <code>\"x,y\"</code> keys, and the cell is free when its key is not in it.</p>",
      ),
      Drill(
        "Lookup object · OPPOSITE[dir]",
        "amp25_opposite",
        Easy,
        "<p>Write <code>isReverse(current, next)</code> with a lookup object, <code>const OPPOSITE = { up: \"down\", ... }</code>, then one comparison. No <code>if</code> or <code>switch</code>.</p>",
      ),
      Drill(
        "?? null · keyToDir for unknown keys",
        "amp26_key_to_dir",
        Easy,
        "<p>Write <code>keyToDir(key)</code> with <code>KEYS[key] ?? null</code>: the direction for a known key, <code>null</code> for any other. A missing key reads as <code>undefined</code>, and <code>??</code> swaps it.</p>",
      ),
      Drill(
        "Array spread · [head, ...snake]",
        "amp27_grow_spread",
        Easy,
        "<p>Write <code>grow(snake, head)</code> with array spread: a new array with <code>head</code> first, then every cell of <code>snake</code>. No <code>unshift</code>; it changes <code>snake</code>.</p>",
      ),
      Drill(
        "slice(0, -1) · drop the tail",
        "amp28_drop_tail",
        Easy,
        "<p>Rewrite <code>dropTail(snake)</code> with <code>slice(0, -1)</code>: every cell but the last, as a new array. No loop, no <code>pop</code>.</p>",
      ),
      Drill(
        "at(-1) · the tail cell",
        "amp29_tail_at",
        Easy,
        "<p>Rewrite <code>tail(snake)</code> with <code>at(-1)</code>: the last cell. No <code>length - 1</code>.</p>",
      ),
      Drill(
        "slice(1) · the next food",
        "amp30_next_food_slice",
        Easy,
        "<p>Write <code>nextFood(food)</code> with <code>slice(1)</code>: the queue once <code>food[0]</code> is eaten. No <code>shift</code>; it changes <code>food</code>.</p>",
      ),
      Drill(
        "Object spread · { ...game, dir }",
        "amp31_with_dir_spread",
        Easy,
        "<p>Rewrite <code>withDir(game, dir)</code> with object spread: a new game with <code>dir</code> changed and every other field kept, including ones the starter forgets. No copying fields by name.</p>",
      ),
      Drill(
        "Array.from · an empty board",
        "amp32_empty_board",
        Easy,
        "<p>Write <code>emptyBoard(width, height)</code> with <code>Array.from({ length: height }, ...)</code>: <code>height</code> rows of <code>width</code> <code>\".\"</code> cells. Each row must be its own array.</p>",
      ),
      Drill(
        "map + join · rows to strings",
        "amp33_rows_map_join",
        Easy,
        "<p>Write <code>drawRows(grid)</code> with <code>map</code> and <code>join(\"\")</code>: each row of one-character cells becomes one string.</p>",
      ),
      Drill(
        "for...of · walk a move string",
        "amp34_moves_for_of",
        Easy,
        "<p>Rewrite <code>follow(start, moves)</code> with <code>for (const move of moves)</code>: a string iterates one character at a time. No index <code>i</code>.</p>",
      ),
      Drill(
        "Array includes · is it a move?",
        "amp35_is_move_includes",
        Easy,
        "<p>Write <code>isMove(ch)</code> with an array's <code>includes</code>. <code>\"UDLR\".includes(ch)</code> looks right but is true for <code>\"\"</code> and <code>\"UD\"</code>.</p>",
      ),
      Drill(
        "Snake: Next Head",
        "amp7_snake_next_head",
        Easy,
        "<p>Write two helpers. A point is <code>[x, y]</code> and row 0 is the top of the board.</p>
<ul>
<li><code>nextHead(head, dir)</code> returns a new point one step from <code>head</code> in <code>dir</code> (<code>\"up\"</code>, <code>\"down\"</code>, <code>\"left\"</code> or <code>\"right\"</code>). Up is <code>y - 1</code>. Leave <code>head</code> unchanged.</li>
<li><code>inBounds(point, width, height)</code> is true when the point is on the board: columns <code>0</code> to <code>width - 1</code>, rows <code>0</code> to <code>height - 1</code>.</li>
</ul>",
      ),
      Drill(
        "Snake: Turn Keys",
        "amp8_snake_turn",
        Easy,
        "<p><strong>Fix and finish.</strong> <code>turn(game, key)</code> handles one key press. A game is <code>{ width, height, snake, dir, food, status }</code>, with the snake head first. Run the starter and read what fails before you edit.</p>
<ul>
<li><code>\"ArrowUp\"</code>, <code>\"w\"</code> or <code>\"W\"</code> means up. ArrowDown/s/S, ArrowLeft/a/A and ArrowRight/d/D work the same way.</li>
<li>Any other key returns the game unchanged.</li>
<li>A turn straight back into the neck (the opposite of <code>dir</code>, when the snake is longer than one cell) is ignored.</li>
<li>A dead game is returned unchanged.</li>
<li>Never change the game you were given. Return a new one when <code>dir</code> changes.</li>
</ul>",
      ),
      Drill(
        "Snake: Move and Grow",
        "amp9_snake_move",
        Medium,
        "<p><strong>Fix and finish.</strong> <code>move(game)</code> runs one tick in <code>game.dir</code>. Run the starter and read what fails before you edit.</p>
<ul>
<li>A head that leaves the board sets <code>status</code> to <code>\"dead\"</code>, and the snake stays where it was.</li>
<li>A head that lands on <code>food[0]</code> grows the snake by one (the tail stays), and the food becomes <code>food.slice(1)</code>.</li>
<li>Otherwise the head moves forward and the tail follows.</li>
<li>A dead game is returned unchanged, and the input is never changed.</li>
</ul>
<p>Ignore running into your own body in this drill.</p>",
      ),
      Drill(
        "Snake: Bite Your Tail",
        "amp10_snake_bite",
        Medium,
        "<p>Write <code>hitsBody(snake, head, eating)</code>. <code>snake</code> is the cells before the move, head first, and <code>head</code> is the cell the head moves into. Return true when <code>head</code> lands on a cell the body still covers after the move.</p>
<ul>
<li>On a move that does not eat, the tail leaves its cell, so moving into it is fine.</li>
<li>On a move that eats, the tail stays, so the same move is a bite.</li>
<li>Do not change <code>snake</code>.</li>
</ul>",
      ),
      Drill(
        "Snake Scores",
        "amp11_snake_scores",
        Medium,
        "<p>Write <code>snakeScores(width, height, food, moves)</code>: the whole game in one function, with points as <code>[x, y]</code>. The snake starts as one cell at <code>[0, 0]</code>. The cells in <code>food</code> appear one at a time, in order, and <code>moves</code> is a string of <code>U</code>, <code>D</code>, <code>L</code> and <code>R</code>.</p>
<ul>
<li>Return one number per move: the food eaten so far after that move.</li>
<li>Return <code>-1</code> for the move that ends the game (a wall or a bite) and for every move after it.</li>
<li>Without eating, the tail leaves its cell, so moving into it is safe. When eating, the tail stays.</li>
</ul>",
      ),
      Drill(
        "Snake: Draw the Board",
        "amp12_snake_render",
        Easy,
        "<p>Write <code>render(game)</code>. It returns <code>height</code> strings, top row first, each <code>width</code> characters long.</p>
<ul>
<li><code>.</code> is an empty cell and <code>o</code> is a body cell.</li>
<li><code>H</code> is the head, or <code>X</code> when <code>status</code> is <code>\"dead\"</code>.</li>
<li><code>*</code> marks <code>food[0]</code> only.</li>
<li>The head is drawn over the food when they share a cell.</li>
<li>Do not change the game.</li>
</ul>",
      ),
    ]),
    #("Domain guesses", [
      Drill(
        "Feature Gate Evaluator",
        "amp6_feature_gate",
        Medium,
        "<p>A guess at the Statsig team's domain. Write <code>evaluate(gate, user, hash)</code> returning <code>{ value, ruleId }</code>.</p>
<ul>
<li>A gate's rules are checked in order. A rule matches when all its conditions hold; a rule with no conditions matches everyone.</li>
<li>A condition reads <code>user.attributes[field]</code>: <code>eq</code> (strict equality), <code>in</code> (one of <code>values</code>), <code>gte</code> (a number at least <code>value</code>). A missing attribute never holds.</li>
<li>The first matching rule decides. The user is in when <code>hash(gate.salt + user.userId) % 10000 &lt; passPercentage * 100</code>, and out otherwise, with that rule's id either way: a user outside the rollout does not fall through to later rules.</li>
<li>No rule matches: <code>{ value: false, ruleId: \"default\" }</code>.</li>
</ul>
<p><code>hash</code> is passed in by the harness (32-bit FNV-1a). Use it: the same user must get the same answer on every call.</p>",
      ),
    ]),
    #("Event logs", [
      Drill(
        "filter · events of one type",
        "amp44_filter_type",
        Easy,
        "<p>Rewrite <code>ofType(events, type)</code> with <code>filter</code>: the events whose <code>event_type</code> is <code>type</code>, in order. No loop.</p>",
      ),
      Drill(
        "Map and ?? 0 · count per user",
        "amp45_count_map",
        Easy,
        "<p>Write <code>countUsers(events)</code>: a <code>Map</code> from <code>user_id</code> to how many events that user sent. Use <code>(counts.get(id) ?? 0) + 1</code>, so a new user starts from 0.</p>",
      ),
      Drill(
        "Spread a Map · [...counts] as pairs",
        "amp46_map_pairs",
        Easy,
        "<p>Write <code>toPairs(counts)</code> with spread: <code>[...counts]</code> turns a <code>Map</code> into <code>[key, value]</code> pairs, in insertion order. For a plain object, <code>Object.entries</code> does the same.</p>",
      ),
      Drill(
        "sort with a tie-break · count, then id",
        "amp47_sort_tie_break",
        Easy,
        "<p>Write <code>rank(pairs)</code> with one comparator: <code>b[1] - a[1]</code> for the biggest count first, then <code>||</code> to fall through to <code>a[0].localeCompare(b[0])</code> when counts tie.</p>",
      ),
      Drill(
        "toSorted · sort without changing the input",
        "amp48_to_sorted",
        Easy,
        "<p>Rewrite <code>byTime(events)</code> with <code>toSorted</code>: <code>sort</code> reorders the caller's array in place, and <code>toSorted</code> returns a sorted copy.</p>",
      ),
      Drill(
        "Set · seen insert_ids",
        "amp49_seen_set",
        Easy,
        "<p>Rewrite <code>hasRepeat(events)</code> with a <code>Set</code> of seen <code>insert_id</code>s: <code>has</code> and <code>add</code>, not <code>includes</code> and <code>push</code>.</p>",
      ),
      Drill(
        "Map.groupBy · events by user",
        "amp50_group_by_user",
        Easy,
        "<p>Write <code>byUser(events)</code> with <code>Map.groupBy</code>: a <code>Map</code> from each <code>user_id</code> to that user's events, in arrival order.</p>",
      ),
      Drill(
        "map with an index · gaps between times",
        "amp51_time_gaps",
        Easy,
        "<p>Write <code>gaps(times)</code> with <code>slice(1).map((time, i) =&gt; ...)</code>: for sorted times, each time minus the one before. In the slice, index <code>i</code> is the previous time's index in <code>times</code>.</p>",
      ),
      Drill(
        "Runs · split sorted times at long gaps",
        "amp52_split_runs",
        Medium,
        "<p>Write <code>splitRuns(times, gapMs)</code> for sorted times: start a new run when the gap since the previous time is more than <code>gapMs</code>. Use <code>at(-1)</code> for the current run and its last time.</p>",
      ),
      Drill(
        "Events Per User",
        "amp15_events_per_user",
        Easy,
        "<p>Apps send events like <code>{ user_id: \"u1\", event_type: \"view_item\", time: 1767603600000, insert_id: \"e1\" }</code>. Write <code>countByUser(events, eventType)</code>: how many events each user sent.</p>
<ul>
<li>When <code>eventType</code> is given, count only events with that <code>event_type</code>. When it is <code>undefined</code>, count every event.</li>
<li>Return <code>[[userId, count], ...]</code>, biggest count first. Ties go to the smaller <code>userId</code> (plain string order).</li>
<li>Users with nothing to count are left out. No events gives <code>[]</code>.</li>
<li>Do not change <code>events</code>.</li>
</ul>
<p>Example: u1 did view_item, add_to_cart and view_item; u2 did view_item. <code>countByUser(events)</code> is <code>[[\"u1\", 3], [\"u2\", 1]]</code>, and <code>countByUser(events, \"view_item\")</code> is <code>[[\"u1\", 2], [\"u2\", 1]]</code>.</p>",
      ),
      Drill(
        "Dedupe Events",
        "amp16_dedupe_events",
        Easy,
        "<p>SDKs retry failed sends, so the same event can arrive twice with the same <code>insert_id</code>. Write <code>dedupe(events)</code>.</p>
<ul>
<li>Keep the first event for each <code>insert_id</code>, even if a later copy differs in other fields.</li>
<li>Keep arrival order (the order of the array), not time order.</li>
<li>An event with no <code>insert_id</code> is always kept.</li>
<li>Return a new array. Do not change <code>events</code>.</li>
</ul>
<p>Example: events with insert_ids <code>a, b, a, (none), (none), b</code> become <code>a, b, (none), (none)</code>, with the first <code>a</code> and the first <code>b</code>.</p>",
      ),
      Drill(
        "Sessionize",
        "amp17_sessions",
        Medium,
        "<p>A session is a run of one user's events with no long pause. Write <code>sessions(events, gapMs)</code>.</p>
<ul>
<li>Events may arrive out of time order. Sort each user's events by <code>time</code> first, without changing <code>events</code>.</li>
<li>A new session starts when the gap since that user's previous event is more than <code>gapMs</code>. A gap of exactly <code>gapMs</code> stays in the same session.</li>
<li>Return <code>[{ userId, start, end, count }]</code>, where <code>start</code> and <code>end</code> are the first and last event times, sorted by <code>userId</code>, then <code>start</code>. No events gives <code>[]</code>.</li>
</ul>
<p>Example with <code>gapMs</code> = 30 minutes: u1 at minutes 0, 20, 50 and 90 gives two sessions, 0 to 50 (count 3) and 90 to 90 (count 1). The gap is measured from the previous event, not from the session's start.</p>",
      ),
    ]),
  ]
}

pub fn category() -> Category {
  Category(
    name,
    list.map(groups(), fn(group) {
      Subcategory(group.0, list.filter_map(group.1, build))
    }),
  )
}

/// One drill by its stem, built as it appears in this track: the Concepts
/// track lists some of these drills as concept steps.
pub fn by_stem(stem: String) -> Result(problem.Problem, Nil) {
  groups()
  |> list.flat_map(fn(group) { group.1 })
  |> list.find(fn(drill) { drill.stem == stem })
  |> result.try(build)
}

fn build(drill: Drill) -> Result(problem.Problem, Nil) {
  use embedded <- result.map(embedded_ts.by_stem(drill.stem))
  Problem(
    title: drill.title,
    prompt: drill.prompt,
    prompt_html: True,
    approach: approaches.for_title(drill.title),
    patterns: [],
    solutions: list.map(embedded.solutions, fn(s) {
      Solution(label: s.0, complexity: s.1, note: s.2, code: s.3)
    }),
    language: TypeScript,
    check: Some(embedded.check),
    quiz: option.None,
    board: option.None,
    difficulty: Some(drill.difficulty),
  )
}
