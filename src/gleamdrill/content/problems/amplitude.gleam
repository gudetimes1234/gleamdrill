//// Amplitude Tech Screen: TypeScript drills for one interview (tsk T252,
//// T382), written for studying locally with `make dev`. The screen is about
//// sixty minutes in your own editor, often "fix and finish" a small program,
//// graded on edge cases and clean code. Candidates report Snake, the employee
//// tree and its cycle follow-up, the schema validator, stringify, dictionary
//// encoding and the linked-list swap; the event-log drills (count, dedupe,
//// sessions) are a guess at the data Amplitude's product works on. Nothing
//// else belongs here: a drill that does not practise one of these is cut
//// (docs/track-audit-2026-12.md).
////
//// One group per question, in the order to study them. Inside a group the
//// one-minute drills that each teach one JavaScript idiom (`some`,
//// `slice(0, -1)`, `toSorted`, ...), checked by `style:` cases, come before
//// the full question they build up to. Catalogue order is browse order and
//// the order queued drills are introduced in, so this list is the order the
//// user sees and studies. Every prompt names the function, its input and
//// output, and gives one example. Starters and solutions are plain
//// JavaScript, which runs unchanged as TypeScript.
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
    #("Dictionary encoding", [
      Drill(
        "split(\",\") · the empty-input trap",
        "amp36_split_empty",
        Easy,
        "<p>Dictionary encoding starts by splitting its input into words. Write <code>words(input)</code>: it takes a string of words separated by commas and returns them as an array. <code>words(\"USA,USA,Mexico\")</code> returns <code>[\"USA\", \"USA\", \"Mexico\"]</code>.</p>
<p>An empty input has no words: <code>words(\"\")</code> returns <code>[]</code>. <code>split</code> alone gets this wrong, because <code>\"\".split(\",\")</code> is <code>[\"\"]</code>, one empty word. Check for <code>\"\"</code> first.</p>",
      ),
      Drill(
        "Map · word to index, first seen first",
        "amp37_first_seen_map",
        Easy,
        "<p>The dictionary gives each different word a number: 0 for the first word, 1 for the next new word, and so on. Write <code>indexWords(words)</code>: it takes an array of words and returns a <code>Map</code> from each different word to its number. <code>indexWords([\"USA\", \"USA\", \"Mexico\", \"Canada\"])</code> returns <code>Map { \"USA\" =&gt; 0, \"Mexico\" =&gt; 1, \"Canada\" =&gt; 2 }</code>.</p>
<p>Use a <code>Map</code>. When a word is new, <code>index.size</code> is how many words came before it, which is its number.</p>",
      ),
      Drill(
        "join(\",\") · numbers to a string",
        "amp40_join_commas",
        Easy,
        "<p>Encoding writes the numbers out with commas between them. <code>joinIndices(nums)</code> takes an array of numbers and returns one string: <code>joinIndices([0, 0, 1])</code> returns <code>\"0,0,1\"</code>, and <code>joinIndices([])</code> returns <code>\"\"</code>.</p>
<p>The starter works. Rewrite it with <code>join(\",\")</code>, with no loop.</p>",
      ),
      Drill(
        "indexOf + slice · split at the first colon",
        "amp38_split_first_colon",
        Easy,
        "<p>Decoding starts by cutting the encoded string into the dictionary and the numbers. Write <code>splitAtColon(text)</code>: it returns <code>[before, after]</code>, the parts of <code>text</code> before and after its first <code>:</code>. <code>splitAtColon(\"USA,Mexico:0,0,1\")</code> returns <code>[\"USA,Mexico\", \"0,0,1\"]</code>.</p>
<p>With no colon it returns <code>[text, \"\"]</code>. Find the colon with <code>indexOf</code> and cut with <code>slice</code>.</p>",
      ),
      Drill(
        "map(Number) · strings to numbers",
        "amp39_map_number",
        Easy,
        "<p>After splitting <code>\"0,10,2\"</code>, the numbers are still strings. <code>toNumbers(parts)</code> takes an array of digit strings and returns them as numbers: <code>toNumbers([\"0\", \"10\", \"2\"])</code> returns <code>[0, 10, 2]</code>.</p>
<p>The starter works. Rewrite it as <code>parts.map(Number)</code>, with no loop. Not <code>map(parseInt)</code>: <code>map</code> passes each item's index as a second argument, and <code>parseInt</code> reads that as the number base, so <code>[\"10\", \"10\"].map(parseInt)</code> is <code>[10, NaN]</code>.</p>",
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
    ]),
    #("Counting events", [
      Drill(
        "filter · events of one type",
        "amp44_filter_type",
        Easy,
        "<p>An event is an object such as <code>{ user_id: \"u1\", event_type: \"view\", time: 1, insert_id: \"e1\" }</code>. Write <code>ofType(events, type)</code>: it takes an array of events and returns the ones whose <code>event_type</code> is <code>type</code>, in the same order. For events e1 (view), e2 (buy) and e3 (view), <code>ofType(events, \"view\")</code> returns e1 and e3.</p>
<p>The starter works. Rewrite it with <code>filter</code>, with no loop.</p>",
      ),
      Drill(
        "Map and ?? 0 · count per user",
        "amp45_count_map",
        Easy,
        "<p>An event is an object such as <code>{ user_id: \"u1\", event_type: \"view\", time: 1, insert_id: \"e1\" }</code>. Write <code>countUsers(events)</code>: it returns a <code>Map</code> from each <code>user_id</code> to how many events that user sent. Events from u1, u2 and u1 give <code>Map { \"u1\" =&gt; 2, \"u2\" =&gt; 1 }</code>.</p>
<p>Add one with <code>counts.set(id, (counts.get(id) ?? 0) + 1)</code>. For a user not seen yet, <code>get</code> returns <code>undefined</code>, and <code>?? 0</code> turns that into 0.</p>",
      ),
      Drill(
        "Spread a Map · [...counts] as pairs",
        "amp46_map_pairs",
        Easy,
        "<p>A <code>Map</code> cannot be sorted, but an array can. Write <code>toPairs(counts)</code>: it takes a Map and returns its <code>[key, value]</code> pairs as an array, in the order they were added. <code>toPairs(new Map([[\"u2\", 1], [\"u1\", 3]]))</code> returns <code>[[\"u2\", 1], [\"u1\", 3]]</code>.</p>
<p>Use spread: <code>[...counts]</code>. For a plain object, <code>Object.entries</code> does the same.</p>",
      ),
      Drill(
        "sort with a tie-break · count, then id",
        "amp47_sort_tie_break",
        Easy,
        "<p>Write <code>rank(pairs)</code>: it takes <code>[userId, count]</code> pairs and returns them sorted, biggest count first. When two counts are equal, the smaller <code>userId</code> goes first. <code>rank([[\"u3\", 1], [\"u1\", 3], [\"u2\", 1]])</code> returns <code>[[\"u1\", 3], [\"u2\", 1], [\"u3\", 1]]</code>.</p>
<p>Use one comparator. <code>b[1] - a[1]</code> puts the bigger count first; it is 0 on a tie, so <code>||</code> falls through to <code>a[0].localeCompare(b[0])</code>.</p>",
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
    ]),
    #("Dedupe, sort, group and sessions", [
      Drill(
        "Set · seen insert_ids",
        "amp49_seen_set",
        Easy,
        "<p>When an app retries a failed send, the same event can arrive twice. Both copies carry the same <code>insert_id</code>. Write <code>hasRepeat(events)</code>: true when two events in the array share an <code>insert_id</code>. Events with insert_ids a, b, a give <code>true</code>; a, b gives <code>false</code>.</p>
<p>The starter works. Rewrite it with a <code>Set</code> of the ids seen so far, using <code>has</code> and <code>add</code> instead of an array's <code>includes</code> and <code>push</code>.</p>",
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
        "toSorted · sort without changing the input",
        "amp48_to_sorted",
        Easy,
        "<p>Write <code>byTime(events)</code>: it returns the events sorted by <code>time</code>, earliest first, and leaves the array it was given in its old order. Events with times 30, 10 and 20 come back in the order 10, 20, 30.</p>
<p>The starter uses <code>sort</code>, which reorders the caller's array. Rewrite it with <code>toSorted</code>, which returns a sorted copy.</p>",
      ),
      Drill(
        "Map.groupBy · events by user",
        "amp50_group_by_user",
        Easy,
        "<p>Write <code>byUser(events)</code>: it returns a <code>Map</code> from each <code>user_id</code> to an array of that user's events, in the order they arrived. Events e1 (u1), e2 (u2) and e3 (u1) give <code>Map { \"u1\" =&gt; [e1, e3], \"u2\" =&gt; [e2] }</code>.</p>
<p>Use <code>Map.groupBy(events, keyOf)</code>: it calls <code>keyOf</code> on each event and puts the event in the group for that key.</p>",
      ),
      Drill(
        "map with an index · gaps between times",
        "amp51_time_gaps",
        Easy,
        "<p>Write <code>gaps(times)</code>: it takes times sorted earliest first and returns each time minus the one before it. <code>gaps([0, 20, 50])</code> returns <code>[20, 30]</code>. One time, or none, gives <code>[]</code>.</p>
<p>Use <code>times.slice(1).map((time, i) =&gt; ...)</code>. The slice starts at <code>times[1]</code>, so inside it <code>i</code> is the index of the previous time: <code>times[i]</code>.</p>",
      ),
      Drill(
        "Runs · split sorted times at long gaps",
        "amp52_split_runs",
        Medium,
        "<p>Write <code>splitRuns(times, gapMs)</code>: it takes times sorted earliest first and splits them into runs, arrays of times with no long pause inside. A new run starts when a time is more than <code>gapMs</code> after the time before it; a gap of exactly <code>gapMs</code> stays in the run. <code>splitRuns([0, 20, 50, 90], 30)</code> returns <code>[[0, 20, 50], [90]]</code>.</p>
<p>No times gives <code>[]</code>. Use <code>runs.at(-1)</code> for the run being built, and <code>at(-1)</code> again for its last time.</p>",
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
    #("Linked lists", [
      Drill(
        "while · walk a linked list",
        "amp42_list_to_array",
        Easy,
        "<p>A linked list is a chain of nodes <code>{ val, next }</code>: <code>next</code> is the next node, or <code>null</code> after the last one. Write <code>toArray(head)</code>: it takes the first node and returns every <code>val</code> in order. For the list 1 -&gt; 2 -&gt; 3, <code>toArray(head)</code> returns <code>[1, 2, 3]</code>. An empty list is <code>null</code>, and <code>toArray(null)</code> returns <code>[]</code>.</p>
<p>Use a <code>while</code> loop: keep a <code>node</code>, collect its <code>val</code>, then step with <code>node = node.next</code> until it is <code>null</code>.</p>",
      ),
      Drill(
        "reduceRight · build a linked list",
        "amp41_build_list",
        Easy,
        "<p>To test list code you need lists. Write <code>buildList(vals)</code>: it takes an array and returns the first node of a linked list of <code>{ val, next }</code> nodes holding those values in order, with <code>next: null</code> on the last one. <code>buildList([1, 2, 3])</code> returns <code>{ val: 1, next: { val: 2, next: { val: 3, next: null } } }</code>, and <code>buildList([])</code> returns <code>null</code>.</p>
<p>Use <code>reduceRight</code>, starting from <code>null</code>: it visits the last value first, so each new node can point at the node built before it.</p>",
      ),
      Drill(
        "Two pointers · kth node from the end",
        "amp43_kth_from_end",
        Medium,
        "<p>Write <code>kthFromEnd(head, k)</code>: it takes the first node of a linked list of <code>{ val, next }</code> nodes and returns the node <code>k</code> places from the end. <code>k = 1</code> is the last node, and <code>k</code> is never more than the length. For 1 -&gt; 2 -&gt; 3 -&gt; 4 -&gt; 5 -&gt; 6 and <code>k = 2</code>, it returns the node holding 5.</p>
<p>Use two pointers and one pass: move <code>ahead</code> forward <code>k</code> nodes, then move <code>ahead</code> and <code>behind</code> together until <code>ahead</code> is <code>null</code>. <code>behind</code> is then on the answer. Return the node itself, not its <code>val</code>.</p>",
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
    #("Snake", [
      Drill(
        "Destructuring · const [dx, dy] = DELTA[dir]",
        "amp18_snake_delta",
        Easy,
        "<p>On a Snake board a point is <code>[x, y]</code>, and row 0 is the top, so up is <code>y - 1</code>. <code>DELTA</code> says how far one step moves in each direction: <code>DELTA.up</code> is <code>[0, -1]</code>. <code>step(head, dir)</code> returns the point one step from <code>head</code> in <code>dir</code>: <code>step([2, 2], \"up\")</code> returns <code>[2, 1]</code>.</p>
<p>The starter works. Rewrite it with array destructuring, <code>const [dx, dy] = DELTA[dir]</code>, so it never writes <code>DELTA[dir][0]</code>.</p>",
      ),
      Drill(
        "Bounds · >= 0 and < width",
        "amp19_snake_in_bounds",
        Easy,
        "<p>Write <code>inBounds([x, y], width, height)</code>: true when the point is on a board <code>width</code> columns wide and <code>height</code> rows tall, that is <code>0 &lt;= x &lt; width</code> and <code>0 &lt;= y &lt; height</code>. On a 5 by 4 board, <code>inBounds([4, 3], 5, 4)</code> is <code>true</code> and <code>inBounds([5, 2], 5, 4)</code> is <code>false</code>.</p>
<p>Compare with <code>&gt;= 0</code> and <code>&lt; width</code>. No <code>width - 1</code>.</p>",
      ),
      Drill(
        "Snake: Next Head",
        "amp7_snake_next_head",
        Easy,
        "<p>Write the two helpers every Snake step starts with. A point is <code>[x, y]</code>, and row 0 is the top of the board.</p>
<ul>
<li><code>nextHead(head, dir)</code> returns a new point one step from <code>head</code> in <code>dir</code> (<code>\"up\"</code>, <code>\"down\"</code>, <code>\"left\"</code> or <code>\"right\"</code>). Up is <code>y - 1</code>. Leave <code>head</code> unchanged. <code>nextHead([2, 2], \"up\")</code> returns <code>[2, 1]</code>.</li>
<li><code>inBounds(point, width, height)</code> is true when the point is on the board: columns <code>0</code> to <code>width - 1</code>, rows <code>0</code> to <code>height - 1</code>. <code>inBounds([5, 2], 5, 4)</code> is <code>false</code>.</li>
</ul>",
      ),
      Drill(
        "Array spread · [head, ...snake]",
        "amp27_grow_spread",
        Easy,
        "<p>A snake is an array of <code>[x, y]</code> cells, head first. Write <code>grow(snake, head)</code>: it returns a new array with <code>head</code> in front of every cell of <code>snake</code>. <code>grow([[1, 0], [0, 0]], [2, 0])</code> returns <code>[[2, 0], [1, 0], [0, 0]]</code>.</p>
<p>Use array spread: <code>[head, ...snake]</code>. Not <code>unshift</code>: it changes <code>snake</code>, and the caller's snake must stay as it was.</p>",
      ),
      Drill(
        "slice(0, -1) · drop the tail",
        "amp28_drop_tail",
        Easy,
        "<p>When the snake moves without eating, its last cell goes. Write <code>dropTail(snake)</code>: a new array of every cell but the last. <code>dropTail([[2, 0], [1, 0], [0, 0]])</code> returns <code>[[2, 0], [1, 0]]</code>.</p>
<p>The starter works. Rewrite it with <code>slice(0, -1)</code>. No loop, and no <code>pop</code>, which would change <code>snake</code>.</p>",
      ),
      Drill(
        "slice(1) · the next food",
        "amp30_next_food_slice",
        Easy,
        "<p>The food is a queue of cells: <code>food[0]</code> is on the board, and the rest appear one at a time. Write <code>nextFood(food)</code>: the queue after <code>food[0]</code> is eaten, as a new array. <code>nextFood([[1, 1], [2, 2], [3, 3]])</code> returns <code>[[2, 2], [3, 3]]</code>, and <code>nextFood([])</code> returns <code>[]</code>.</p>
<p>Use <code>slice(1)</code>. Not <code>shift</code>: it changes <code>food</code>.</p>",
      ),
      Drill(
        "Object spread · { ...game, dir }",
        "amp31_with_dir_spread",
        Easy,
        "<p>A Snake game is an object such as <code>{ width, height, snake, dir, food, status }</code>. Write <code>withDir(game, dir)</code>: a new game with <code>dir</code> changed and every other field kept, whatever fields the game has. <code>withDir({ dir: \"right\", score: 7 }, \"up\")</code> returns <code>{ dir: \"up\", score: 7 }</code>.</p>
<p>The starter copies the six fields by name, so it drops any other field. Rewrite it with object spread: <code>{ ...game, dir }</code>.</p>",
      ),
      Drill(
        "Snake: Move and Grow",
        "amp9_snake_move",
        Medium,
        "<p><strong>Fix and finish.</strong> A game is <code>{ width, height, snake, dir, food, status }</code>: <code>snake</code> is a list of <code>[x, y]</code> cells, head first, row 0 is the top, <code>food[0]</code> is the food on the board, and <code>status</code> is <code>\"playing\"</code> or <code>\"dead\"</code>. <code>move(game)</code> runs one tick in <code>game.dir</code> and returns the new game. Run the starter and read what fails before you edit.</p>
<ul>
<li>A head that leaves the board sets <code>status</code> to <code>\"dead\"</code>, and the snake stays where it was.</li>
<li>A head that lands on <code>food[0]</code> grows the snake by one (the tail stays), and the food becomes <code>food.slice(1)</code>.</li>
<li>Otherwise the head moves forward and the tail follows.</li>
<li>A dead game is returned unchanged, and the input is never changed.</li>
</ul>
<p>Example on a 5 by 5 board: heading right with <code>snake</code> <code>[[2, 2], [1, 2], [0, 2]]</code>, one move gives <code>[[3, 2], [2, 2], [1, 2]]</code>. Ignore running into your own body in this drill.</p>",
      ),
      Drill(
        "Element compare · arrays are never ===",
        "amp20_same_point",
        Easy,
        "<p>Write <code>samePoint(a, b)</code>: true when the two <code>[x, y]</code> points are the same cell. <code>samePoint([1, 2], [1, 2])</code> is <code>true</code>, and <code>samePoint([1, 2], [2, 1])</code> is <code>false</code>.</p>
<p>Compare x with x and y with y. <code>a === b</code> asks whether they are the very same array, so <code>[1, 2] === [1, 2]</code> is <code>false</code>.</p>",
      ),
      Drill(
        "some · is the point on the snake?",
        "amp21_on_snake_some",
        Easy,
        "<p>Write <code>onSnake(snake, point)</code>: true when any cell of <code>snake</code>, an array of <code>[x, y]</code> cells, is the same cell as <code>point</code>. <code>onSnake([[2, 2], [1, 2], [0, 2]], [0, 2])</code> is <code>true</code>, and <code>onSnake([[2, 2], [1, 2]], [2, 1])</code> is <code>false</code>.</p>
<p>The starter works. Rewrite it with <code>some</code>, with no <code>for</code> loop.</p>",
      ),
      Drill(
        "at(-1) · the tail cell",
        "amp29_tail_at",
        Easy,
        "<p>The tail is the snake's last cell. Write <code>tail(snake)</code>: <code>tail([[2, 0], [1, 0], [0, 0]])</code> returns <code>[0, 0]</code>, and an empty snake gives <code>undefined</code>.</p>
<p>The starter works. Rewrite it with <code>at(-1)</code>; a negative index counts from the end. No <code>length - 1</code>.</p>",
      ),
      Drill(
        "Template literal · pointKey([x, y])",
        "amp22_point_key",
        Easy,
        "<p>A Set compares arrays by identity, so <code>new Set([[3, 4]]).has([3, 4])</code> is <code>false</code>. To keep cells in a Set, turn each into a string key. Write <code>pointKey([x, y])</code>: <code>pointKey([3, 4])</code> returns <code>\"3,4\"</code>.</p>
<p>Use a template literal, <code>`${x},${y}`</code>, not <code>+</code>. Keep the comma: without it, <code>[1, 12]</code> and <code>[11, 2]</code> would both be <code>\"112\"</code>.</p>",
      ),
      Drill(
        "new Set · the occupied cells",
        "amp23_occupied_set",
        Easy,
        "<p>Write <code>occupied(snake)</code>: a <code>Set</code> holding the <code>\"x,y\"</code> key of every cell of <code>snake</code>. <code>occupied([[2, 2], [1, 2], [0, 2]])</code> returns <code>Set { \"2,2\", \"1,2\", \"0,2\" }</code>.</p>
<p>Build it in one expression: map the cells to keys and pass that array straight to <code>new Set(...)</code>.</p>",
      ),
      Drill(
        "Set.has · is the cell free?",
        "amp24_cell_free_has",
        Easy,
        "<p>Write <code>isFree(occupied, [x, y])</code>. <code>occupied</code> is a Set of <code>\"x,y\"</code> keys for the cells the snake covers; the cell is free when its key is not in it. <code>isFree(new Set([\"0,0\", \"1,0\"]), [2, 0])</code> is <code>true</code>, and with <code>[1, 0]</code> it is <code>false</code>.</p>
<p>Use <code>has</code> with the cell's key.</p>",
      ),
      Drill(
        "Snake: Bite Your Tail",
        "amp10_snake_bite",
        Medium,
        "<p>Write <code>hitsBody(snake, head, eating)</code>: does this move bite the snake? <code>snake</code> is its <code>[x, y]</code> cells before the move, head first; <code>head</code> is the cell the head moves into; <code>eating</code> is true when that cell has the food. Return true when <code>head</code> lands on a cell the body still covers after the move.</p>
<ul>
<li>On a move that does not eat, the tail leaves its cell, so moving into it is fine.</li>
<li>On a move that eats, the tail stays, so the same move is a bite.</li>
<li>Do not change <code>snake</code>.</li>
</ul>
<p>Example: with <code>snake</code> <code>[[1, 1], [2, 1], [2, 2], [1, 2]]</code>, the tail is <code>[1, 2]</code>. <code>hitsBody(snake, [1, 2], false)</code> is <code>false</code>, and <code>hitsBody(snake, [1, 2], true)</code> is <code>true</code>.</p>",
      ),
      Drill(
        "Lookup object · OPPOSITE[dir]",
        "amp25_opposite",
        Easy,
        "<p>A snake cannot turn straight back into itself. Write <code>isReverse(current, next)</code>: true when direction <code>next</code> points the opposite way to <code>current</code>. <code>isReverse(\"up\", \"down\")</code> is <code>true</code>, and <code>isReverse(\"up\", \"left\")</code> is <code>false</code>.</p>
<p>Use a lookup object, <code>const OPPOSITE = { up: \"down\", down: \"up\", ... }</code>, then one comparison. No <code>if</code> or <code>switch</code>.</p>",
      ),
      Drill(
        "for...of · walk a move string",
        "amp34_moves_for_of",
        Easy,
        "<p>The next drill gives its moves as a string such as <code>\"RRD\"</code>: <code>U</code> is up, <code>D</code> down, <code>L</code> left, <code>R</code> right. <code>follow(start, moves)</code> returns where a point ends up after every move: <code>follow([0, 0], \"RRD\")</code> returns <code>[2, 1]</code>.</p>
<p>The starter works. Rewrite its loop as <code>for (const move of moves)</code>: a string iterates one character at a time, so there is no index <code>i</code>.</p>",
      ),
      Drill(
        "Snake Scores",
        "amp11_snake_scores",
        Medium,
        "<p>Write <code>snakeScores(width, height, food, moves)</code>: a whole game of Snake in one function, with points as <code>[x, y]</code> and row 0 at the top. The snake starts as one cell at <code>[0, 0]</code>. The cells in <code>food</code> appear one at a time, in order, and <code>moves</code> is a string of <code>U</code>, <code>D</code>, <code>L</code> and <code>R</code>.</p>
<ul>
<li>Return one number per move: the food eaten so far after that move.</li>
<li>Return <code>-1</code> for the move that ends the game (leaving the board, or a bite) and for every move after it.</li>
<li>Without eating, the tail leaves its cell, so moving into it is safe. When eating, the tail stays.</li>
</ul>
<p>Example: <code>snakeScores(3, 2, [[2, 1], [1, 0]], \"RDRULU\")</code> returns <code>[0, 0, 1, 1, 2, -1]</code>.</p>",
      ),
      Drill(
        "Snake",
        "amp1_snake",
        Medium,
        "<p><strong>Fix and finish.</strong> The starter is a Snake game written in a hurry: it runs, and some of it is wrong. Run it, read what fails, then fix the bugs and finish the TODO.</p>
<p><code>createGame(width, height, snake, food)</code> starts a game with <code>status</code> <code>\"playing\"</code>. <code>snake</code> is a list of <code>[x, y]</code> cells, head first; row 0 is the top. The starting heading comes from the head and the cell behind it (a one-cell snake heads right). <code>food</code> is a queue: <code>food[0]</code> is on the board, the rest appear one at a time as each is eaten.</p>
<p><code>step(game, dir)</code> returns the next state and never changes the game it is given:</p>
<ul>
<li>A turn straight back the way the snake is heading is ignored; it keeps going.</li>
<li>Leaving the board, or running into its own body, sets <code>status</code> to <code>\"dead\"</code> and leaves the snake where it was. A dead game stays dead.</li>
<li>Moving onto <code>food[0]</code> eats it: the snake grows by exactly one and the queue moves on. With the queue empty the game simply continues.</li>
<li>The tail moves away on the same tick, so chasing your own tail is legal.</li>
</ul>
<p>Example: <code>createGame(5, 5, [[2, 2], [1, 2], [0, 2]], [[4, 4]])</code> heads right, and <code>step(game, \"right\")</code> gives a snake of <code>[[3, 2], [2, 2], [1, 2]]</code>.</p>",
      ),
    ]),
    #("Employee tree", [
      Drill(
        "Employee Tree Rules",
        "amp3_employee_tree",
        Medium,
        "<p>An org chart is a tree of employees: <code>{ id, name, salary, reports }</code>, where <code>reports</code> is the list of their direct reports. Write <code>validateTree(root)</code>: it returns every rule broken, anywhere in the tree, as <code>{ path, rule }</code>. The path is the ids from the root down, joined with <code>/</code>: <code>ceo/cto/ann</code>.</p>
<ul>
<li><code>\"missing name\"</code>: the name is empty or only spaces.</li>
<li><code>\"not paid less than manager\"</code>: salary is not below their direct manager's.</li>
<li><code>\"too many reports\"</code>: more than <code>MAX_REPORTS</code> (3) direct reports.</li>
<li><code>\"duplicate id\"</code>: the id appears more than once in the tree. Flag every copy.</li>
</ul>
<p>An employee can break several rules. Violations may come back in any order. Example: a <code>ceo</code> paid 300 with one report <code>cto</code>, also paid 300, gives <code>[{ path: \"ceo/cto\", rule: \"not paid less than manager\" }]</code>.</p>",
      ),
      Drill(
        "Employee Manager Cycle",
        "amp4_employee_cycle",
        Medium,
        "<p>The follow-up to the tree: the same company as a flat list of <code>{ id, managerId }</code> rows, where a bad import may have created a loop. <code>managerId</code> is <code>null</code> at the top, and a <code>managerId</code> naming nobody also counts as the top.</p>
<p>Write <code>findCycle(rows)</code>. Walk up from each employee in list order, manager by manager, and return the first cycle found: the ids around it in walking order, closed by repeating the first. Someone who manages themselves gives <code>[\"a\", \"a\"]</code>. The employees leading into a loop are not part of it. Return <code>null</code> when there is no cycle.</p>
<p>Example: <code>findCycle([{ id: \"a\", managerId: \"b\" }, { id: \"b\", managerId: \"a\" }])</code> returns <code>[\"a\", \"b\", \"a\"]</code>.</p>",
      ),
    ]),
    #("Schema validator and stringify", [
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
<p>Paths start at <code>$</code>, the whole value: <code>$.address.zip</code>, <code>$.tags[2]</code>, <code>$[1].id</code>. Errors may come back in any order.</p>
<p>Example: <code>validate({ name: \"Ada\", age: \"36\" }, { type: \"object\", properties: { name: { type: \"string\" }, age: { type: \"number\" } } })</code> returns <code>[{ path: \"$.age\", reason: \"wrong type\" }]</code>.</p>",
      ),
      Drill(
        "JSON.stringify",
        "amp5_stringify",
        Hard,
        "<p>Write <code>stringify(value)</code>: the one-argument <code>JSON.stringify(value)</code>, without calling it. The harness checks your output against the real one. <code>stringify({ a: [1, \"x\"], b: undefined })</code> returns <code>'{\"a\":[1,\"x\"]}'</code>.</p>
<ul>
<li>Strings: escape <code>\"</code> and <code>\\</code>, use <code>\\n</code> <code>\\t</code> <code>\\r</code> <code>\\b</code> <code>\\f</code>, and write other characters below U+0020 as <code>\\u00XX</code>. A lone surrogate (one half of a two-part character such as an emoji, U+D800 to U+DFFF, with its partner missing) is written as <code>\\udXXX</code>. Other unicode passes through.</li>
<li>Numbers: <code>NaN</code> and the infinities become <code>null</code>.</li>
<li><code>undefined</code>, functions and symbols are dropped from objects and become <code>null</code> in arrays; at the top level the result is <code>undefined</code>.</li>
<li>A value with a <code>toJSON</code> method is replaced by what it returns, called with the key (<code>\"\"</code> at the top, the index as a string in an array). That is how a <code>Date</code> becomes a string.</li>
<li>A circular reference (an object that contains itself) throws a <code>TypeError</code>, as does a BigInt. The same object appearing twice is not circular.</li>
</ul>",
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

/// A drill's stem by its title in this track: how a drill played here is
/// matched to the concept whose steps list it (tsk T382).
pub fn stem_of(title: String) -> Result(String, Nil) {
  groups()
  |> list.flat_map(fn(group) { group.1 })
  |> list.find(fn(drill) { drill.title == title })
  |> result.map(fn(drill) { drill.stem })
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
