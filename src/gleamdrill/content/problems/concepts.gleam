//// Concepts: short "fix this" and "finish this" drills, grouped by the idea
//// they practise (tsk T407, docs/prd/coach.md milestone 4). Each concept in
//// drills/concepts/*.txt becomes one subcategory here, its steps in order,
//// so every step can be played today; the coach's sessions serve three or
//// four of them at a time.
////
//// A step is an ordinary TypeScript drill (drills/ts), with a hand-written
//// starter that runs and fails: a reference solution with one seeded bug,
//// or with one to three key lines blanked as `// TODO:` comments. Starters
//// and solutions are plain JavaScript. Steps that are Amplitude Tech Screen
//// drills (`amp*`) are listed with that track's title and prompt; the new
//// ones (`cll*`, `cbs*`, `ctr*`, `csn*`, `cty*`, `crv*`) carry theirs here.
//// Prompts are trusted HTML. A concept's `groups` only set how the concepts
//// list is grouped; every concept stays on this track.

import gleam/list
import gleam/option.{Some}
import gleam/result
import gleamdrill/content/problem.{
  type Category, type Difficulty, type ProblemRef, Category, Easy, Medium,
  Problem, Solution, Subcategory, TypeScript,
}
import gleamdrill/content/problems/amplitude
import gleamdrill/content/problems/generated/approaches
import gleamdrill/content/problems/generated/concepts as concept_list
import gleamdrill/content/problems/generated/embedded_ts
import wire.{ProblemRef}

pub const name = "Concepts"

type Step {
  Step(title: String, difficulty: Difficulty, prompt: String)
}

/// The steps written for this track, by stem.
fn own_step(stem: String) -> Result(Step, Nil) {
  case stem {
    // --- Linked list pointers
    "cll01_fix_reverse_list" ->
      Ok(Step(
        "Fix: reverse a linked list that loses the rest",
        Easy,
        "<p><strong>Fix.</strong> <code>reverseList(head)</code> should reverse a singly linked list of <code>{ val, next }</code> nodes in place and return the new head, so <code>1 -&gt; 2 -&gt; 3</code> becomes <code>3 -&gt; 2 -&gt; 1</code>. It returns only a scrap of the list. Run it, read what comes back, and find the moment the rest of the list becomes unreachable.</p>",
      ))
    "cll02_finish_merge_lists" ->
      Ok(Step(
        "Finish: merge two sorted lists",
        Easy,
        "<p><strong>Finish.</strong> <code>mergeTwoLists(list1, list2)</code> takes the first nodes of two sorted linked lists of <code>{ val, next }</code> nodes and joins them into one sorted list, reusing their nodes. It returns the new first node. 1 -&gt; 2 -&gt; 4 and 1 -&gt; 3 -&gt; 4 give 1 -&gt; 1 -&gt; 2 -&gt; 3 -&gt; 4 -&gt; 4.</p>
<p>The list is built behind <code>dummy</code>, a spare node placed before the real first node so that every node, the first included, is attached the same way. The comparison is written. Fill in the two TODOs: one keeps <code>tail</code> on the last node of the merged list, the other attaches whatever is left once one list runs out.</p>",
      ))
    "cll03_fix_remove_nth" ->
      Ok(Step(
        "Fix: remove the nth node from the end, one node off",
        Medium,
        "<p><strong>Fix.</strong> <code>removeNthFromEnd(head, n)</code> takes the first node of a linked list of <code>{ val, next }</code> nodes, removes the <code>n</code>th node from the end (<code>n = 1</code> is the last node) and returns the first node. A list shorter than <code>n</code> comes back unchanged. 1 -&gt; 2 -&gt; 3 -&gt; 4 -&gt; 5 with <code>n = 2</code> gives 1 -&gt; 2 -&gt; 3 -&gt; 5.</p>
<p>Two pointers, <code>ahead</code> and <code>behind</code>, start on <code>dummy</code>, a spare node placed before the first node, and walk with a fixed gap. It removes the wrong node, and crashes on some lists. Run it and check how far apart the pointers really are.</p>",
      ))
    "cll04_fix_cycle_check" ->
      Ok(Step(
        "Fix: cycle check that crashes at the end",
        Easy,
        "<p><strong>Fix.</strong> <code>hasCycle(head)</code> takes the first node of a linked list of <code>{ val, next }</code> nodes. It returns true when following <code>next</code> comes back to a node already visited, and false when the list ends at <code>null</code>. 3 -&gt; 2 -&gt; 0 -&gt; -4 with the last node pointing back to the 2 gives true; 1 -&gt; 2 -&gt; <code>null</code> gives false.</p>
<p>A slow pointer takes one step at a time and a fast one takes two; on a loop, fast catches up with slow. It finds every loop, but some plain lists crash it. Run it and look at what the fast pointer reads on its last move.</p>",
      ))
    // --- Binary search
    "cbs01_fix_never_ends" ->
      Ok(Step(
        "Fix: binary search that never ends",
        Easy,
        "<p><strong>Fix.</strong> <code>search(nums, target)</code> takes an array sorted smallest first, with no repeats, and returns the index of <code>target</code>, or <code>-1</code> when it is not there. <code>search([-1, 0, 3, 5, 9, 12], 9)</code> returns <code>4</code>.</p>
<p>It finds some targets, and on others the loop never stops (the harness stops it after 10000 reads). Run it, look at which cases hang, and work out why the range stops getting smaller.</p>",
      ))
    "cbs02_fix_misses_last" ->
      Ok(Step(
        "Fix: binary search that misses the last candidate",
        Easy,
        "<p><strong>Fix.</strong> <code>search(nums, target)</code> takes an array sorted smallest first, with no repeats, and returns the index of <code>target</code>, or <code>-1</code> when it is not there. <code>search([-1, 0, 3, 5, 9, 12], 12)</code> returns <code>5</code>.</p>
<p><code>left</code> and <code>right</code> are the first and last indexes still in the running. It misses targets that are there, including the only item of a one-item array. Run it and decide what the loop should do when only one index is left.</p>",
      ))
    "cbs04_fix_insert_position" ->
      Ok(Step(
        "Fix: search insert position, one short",
        Easy,
        "<p><strong>Fix.</strong> <code>searchInsert(nums, target)</code> takes an array sorted smallest first, with no repeats. It returns the index of <code>target</code>, or, when it is not there, the index where it would go to keep the array sorted. <code>searchInsert([1, 3, 5, 6], 2)</code> returns <code>1</code>, and <code>searchInsert([1, 3, 5, 6], 7)</code> returns <code>4</code>.</p>
<p>So the answer can be anything from <code>0</code> to <code>nums.length</code>. One kind of target comes back one index too early. Run it and check that every possible answer is inside the range the search starts with.</p>",
      ))
    "cbs05_finish_min_rotated" ->
      Ok(Step(
        "Finish: minimum of a rotated sorted array",
        Medium,
        "<p><strong>Finish.</strong> <code>findMin(nums)</code> takes a sorted array with no repeats that was rotated: some items from the front were moved to the back, so <code>[0, 1, 2, 4, 5, 6, 7]</code> may arrive as <code>[4, 5, 6, 7, 0, 1, 2]</code>. It returns the smallest value, here <code>0</code>, in O(log n) time.</p>
<p>The values climb, drop once (7 to 0 here), and climb again; the smallest value is just after the drop. Comparing <code>nums[mid]</code> with <code>nums[right]</code> tells you whether <code>mid</code> is before the drop or after it. Fill in the two TODOs.</p>",
      ))
    "cbs06_fix_search_rotated" ->
      Ok(Step(
        "Fix: search a rotated array that discards the wrong half",
        Medium,
        "<p><strong>Fix.</strong> <code>search(nums, target)</code> takes a sorted array with no repeats that was rotated (some items from the front moved to the back, so <code>[0, 1, 2, 4, 5, 6, 7]</code> may arrive as <code>[4, 5, 6, 7, 0, 1, 2]</code>). It returns the index of <code>target</code>, or <code>-1</code>. <code>search([4, 5, 6, 7, 0, 1, 2], 0)</code> returns <code>4</code>.</p>
<p>At each step one of the two halves around <code>mid</code> is sorted: search it if <code>target</code> is inside it, and the other half if not. On some short ranges it picks the wrong half and throws the target away. Run it and look at what happens when <code>left</code> and <code>mid</code> are the same index.</p>",
      ))
    "cbs07_finish_koko" ->
      Ok(Step(
        "Finish: Koko eating bananas, binary search on the answer",
        Medium,
        "<p><strong>Finish.</strong> Koko eats from <code>piles</code> of bananas at a fixed speed: each hour she picks one pile and eats up to that many bananas from it. <code>minEatingSpeed(piles, h)</code> returns the slowest whole speed that finishes every pile within <code>h</code> hours. <code>minEatingSpeed([3, 6, 7, 11], 8)</code> returns <code>4</code>.</p>
<p>Here the binary search is over speeds, not over the array: from 1 to the biggest pile. If a speed is fast enough, every faster one is too, so the answer is where \"too slow\" turns into \"fast enough\". <code>hours</code> is written. Fill in the two TODOs: what does a fast-enough speed tell you, and what does a too-slow one?</p>",
      ))
    // --- Tree traversal
    "ctr01_fix_invert_tree" ->
      Ok(Step(
        "Fix: invert a binary tree that loses a child",
        Easy,
        "<p><strong>Fix.</strong> <code>invertTree(root)</code> mirrors a binary tree in place, swapping the left and right child of every node, and returns the root. Trees are written level by level, as in the test output, with <code>null</code> for a missing child: <code>[3, 9, 20, null, null, 15, 7]</code> is 3 with children 9 and 20, and 20 with children 15 and 7. <code>[2, 1, 3]</code> becomes <code>[2, 3, 1]</code>.</p>
<p>The tree it gives back has the same subtree on both sides. Run it and find the child that gets overwritten before it is used.</p>",
      ))
    "ctr02_fix_max_depth" ->
      Ok(Step(
        "Fix: maximum depth with the wrong base case",
        Easy,
        "<p><strong>Fix.</strong> <code>maxDepth(root)</code> returns how many nodes are on the longest path from the root down to a leaf (a node with no children), and <code>0</code> for an empty tree (<code>null</code>). Trees are written level by level, as in the test output, with <code>null</code> for a missing child: <code>[3, 9, 20, null, null, 15, 7]</code> is 3 with children 9 and 20, and 20 with children 15 and 7. Its depth is 3.</p>
<p>It works when every node has two children or none, and crashes on other trees. Run it and decide which tree is the smallest one the recursion has to answer.</p>",
      ))
    "ctr03_finish_depth_by_levels" ->
      Ok(Step(
        "Finish: maximum depth, one level at a time",
        Easy,
        "<p><strong>Finish.</strong> <code>maxDepth(root)</code> returns the number of levels in a binary tree, and <code>0</code> for an empty tree, without recursion. Trees are written level by level, as in the test output, with <code>null</code> for a missing child: <code>[3, 9, 20, null, null, 15, 7]</code> is 3 with children 9 and 20, and 20 with children 15 and 7. Its depth is 3.</p>
<p>It holds one whole level in an array, counts it, and builds the next level from it. Right now every tree comes back as depth 1. Fill in the TODO that builds the next level.</p>",
      ))
    "ctr04_fix_same_tree" ->
      Ok(Step(
        "Fix: same tree that says yes too often",
        Easy,
        "<p><strong>Fix.</strong> <code>isSameTree(p, q)</code> is true when two binary trees have the same shape and the same value in every node. Trees are written level by level, as in the test output, with <code>null</code> for a missing child: <code>[3, 9, 20, null, null, 15, 7]</code> is 3 with children 9 and 20, and 20 with children 15 and 7. <code>isSameTree([1, 2, 3], [1, 2, 3])</code> is true, and <code>isSameTree([1, 2], [1, null, 2])</code> is false.</p>
<p>It says the trees match when one has a node the other lacks. Run it and look at what it answers when only one side is empty.</p>",
      ))
    "ctr05_finish_level_order" ->
      Ok(Step(
        "Finish: level order traversal",
        Easy,
        "<p><strong>Finish.</strong> <code>levelOrder(root)</code> returns a binary tree's values level by level, left to right. Trees are written level by level, as in the test output, with <code>null</code> for a missing child: <code>[3, 9, 20, null, null, 15, 7]</code> is 3 with children 9 and 20, and 20 with children 15 and 7. <code>levelOrder</code> of it returns <code>[[3], [9, 20], [15, 7]]</code>.</p>
<p>The queue holds nodes still to visit, and <code>size</code>, read before the inner loop, says how many of them belong to this level. Fill in the TODO so the next level is waiting when this one is done.</p>",
      ))
    "ctr06_fix_validate_bst" ->
      Ok(Step(
        "Fix: validate a BST that forgets an ancestor",
        Medium,
        "<p><strong>Fix.</strong> <code>isValidBST(root)</code> is true when a binary tree is a binary search tree: every value in a node's left subtree is smaller than the node, and every value in its right subtree is bigger, with no equal values. Trees are written level by level, as in the test output, with <code>null</code> for a missing child: <code>[3, 9, 20, null, null, 15, 7]</code> is 3 with children 9 and 20, and 20 with children 15 and 7. <code>[2, 1, 3]</code> is valid; <code>[5, 1, 4, null, null, 3, 6]</code> is not, because 4 is right of 5 but smaller.</p>
<p><code>within</code> carries the range of values the ancestors allow. It accepts trees where a node deep on the right is smaller than an ancestor above it. Run it and check what range each recursive call passes down.</p>",
      ))
    "ctr07_finish_lca_bst" ->
      Ok(Step(
        "Finish: lowest common ancestor in a BST",
        Medium,
        "<p><strong>Finish.</strong> In a binary search tree, every value left of a node is smaller and every value right of it is bigger. <code>lowestCommonAncestor(root, p, q)</code> returns the value of the deepest node that has both values <code>p</code> and <code>q</code> below it or at it; the tree holds both. Trees are written level by level, as in the test output, with <code>null</code> for a missing child: <code>[3, 9, 20, null, null, 15, 7]</code> is 3 with children 9 and 20, and 20 with children 15 and 7. In <code>[6, 2, 8, 0, 4, 7, 9, null, null, 3, 5]</code>, <code>p = 3</code> and <code>q = 5</code> give <code>4</code>.</p>
<p>Use the ordering to choose a side at each node; there is no need to find <code>p</code> or <code>q</code> first. Fill in the two TODOs.</p>",
      ))
    // --- Snake
    "csn01_fix_move_mutates" ->
      Ok(Step(
        "Fix: snake move that changes the game it was given",
        Easy,
        "<p><strong>Fix.</strong> A Snake game is <code>{ width, height, snake, dir, food, status }</code>: <code>snake</code> is a list of <code>[x, y]</code> cells, head first, row 0 is the top, and <code>food[0]</code> is the food on the board. <code>move(game)</code> runs one tick in <code>game.dir</code> and returns the new game. On a 5 by 5 board, heading right with <code>snake</code> <code>[[2, 2], [1, 2], [0, 2]]</code> gives <code>[[3, 2], [2, 2], [1, 2]]</code>.</p>
<p>Walls, food and growth all follow the rules, but the game you pass in is different afterwards, and <code>move</code> must never change it. Run it and find the array that is changed in place.</p>",
      ))
    "csn02_fix_step_reverse" ->
      Ok(Step(
        "Fix: snake step that stops on a reverse",
        Easy,
        "<p><strong>Fix.</strong> <code>createGame(width, height, snake, food)</code> starts a Snake game, heading the way the head faces from the cell behind it, and <code>step(game, dir)</code> returns the next state. A turn straight back the way the snake is heading must be ignored, and the snake keeps going. A snake <code>[[2, 2], [1, 2], [0, 2]]</code> heading right, given <code>step(game, \"left\")</code>, moves right to <code>[[3, 2], [2, 2], [1, 2]]</code>.</p>
<p>Here the snake stands still on a reversed turn instead. Run it and make a reversed turn behave like no turn at all.</p>",
      ))
    "csn03_finish_step_bite" ->
      Ok(Step(
        "Finish: snake step that knows when it bites itself",
        Medium,
        "<p><strong>Finish.</strong> <code>createGame(width, height, snake, food)</code> starts a Snake game and <code>step(game, dir)</code> returns the next state. Everything works except running into your own body, which must set <code>status</code> to <code>\"dead\"</code> and leave the snake where it was. Example: the snake <code>[[1, 1], [2, 1], [2, 2], [1, 2]]</code> heading left, stepping <code>\"down\"</code> onto <code>[1, 2]</code> where the food is, is dead.</p>
<p>Moving into the tail's cell is legal when the snake is not eating, because the tail moves away on the same tick. When it eats, the tail stays. Fill in the TODO.</p>",
      ))
    // --- Trees and cycles
    "cty01_finish_reports_map" ->
      Ok(Step(
        "Finish: a map from each manager to their reports",
        Easy,
        "<p><strong>Finish.</strong> <code>reportsByManager(rows)</code> takes a flat list of <code>{ id, managerId }</code> rows and returns a <code>Map</code> from every employee's id to the ids of their direct reports, in list order, with <code>[]</code> for someone nobody reports to. <code>managerId</code> is <code>null</code> at the top, and a <code>managerId</code> that names nobody also counts as the top.</p>
<p>Example: rows ceo (manager <code>null</code>), a and b (manager ceo) and c (manager a) give <code>Map { ceo =&gt; [a, b], a =&gt; [c], b =&gt; [], c =&gt; [] }</code>. Every list is set up already. Fill in the TODO that puts each employee on their manager's list, without crashing on the top.</p>",
      ))
    "cty02_fix_self_manager" ->
      Ok(Step(
        "Fix: manager cycle check that misses the shortest loop",
        Easy,
        "<p><strong>Fix.</strong> <code>hasCycle(rows)</code> takes <code>{ id, managerId }</code> rows and is true when some employee, walking up from manager to manager, comes back to someone already on the walk. <code>managerId</code> is <code>null</code> at the top, and a <code>managerId</code> that names nobody also counts as the top. <code>hasCycle([{ id: \"a\", managerId: \"b\" }, { id: \"b\", managerId: \"a\" }])</code> is true.</p>
<p>It finds loops of two or more people and misses others. Run it, look at the rows of the cases that fail, and check every way the walk can stop.</p>",
      ))
    "cty03_finish_headcount" ->
      Ok(Step(
        "Finish: headcount below every manager",
        Easy,
        "<p><strong>Finish.</strong> An org chart is a tree of <code>{ id, reports }</code> nodes, where <code>reports</code> are the direct reports. <code>headcount(root)</code> returns a <code>Map</code> from every id to the number of people below them: their reports, their reports' reports, and so on down. A <code>ceo</code> with reports <code>a</code> and <code>b</code> gives <code>Map { ceo =&gt; 2, a =&gt; 0, b =&gt; 0 }</code>.</p>
<p>The helper <code>count(employee)</code> returns the size of an employee's whole subtree, the employee included. Fill in the two TODOs: one grows <code>size</code> from the reports, the other records the answer for this employee.</p>",
      ))
    // --- Recursion over values
    "crv01_finish_type_of" ->
      Ok(Step(
        "Finish: tell null, arrays and objects apart",
        Easy,
        "<p><strong>Finish.</strong> <code>typeOf(value)</code> takes a JSON-like value and names its kind: <code>\"null\"</code>, <code>\"array\"</code>, <code>\"object\"</code>, <code>\"string\"</code>, <code>\"number\"</code> or <code>\"boolean\"</code>. <code>typeOf([1])</code> returns <code>\"array\"</code> and <code>typeOf(null)</code> returns <code>\"null\"</code>.</p>
<p><code>typeof</code> on its own says <code>\"object\"</code> for null, arrays and objects alike. Fill in the two TODOs so null and arrays get their own names, without turning <code>0</code>, <code>\"\"</code> or <code>false</code> into something else.</p>",
      ))
    "crv02_fix_count_leaves" ->
      Ok(Step(
        "Fix: count every plain value, however deep",
        Easy,
        "<p><strong>Fix.</strong> <code>countLeaves(value)</code> counts the plain values inside a JSON-like value: every string, number, boolean and <code>null</code>, however deep it sits in objects and arrays. An empty object or array holds none. <code>countLeaves({ id: 1, tags: [\"a\", \"b\"] })</code> returns <code>3</code>.</p>
<p>It uses the <code>typeOf</code> helper at the top of the file. It is right for objects of plain values and wrong for others. Run it, compare the cases that pass with those that fail, and check which kinds of value the recursion opens.</p>",
      ))
    "crv03_finish_stringify_arrays" ->
      Ok(Step(
        "Finish: stringify for arrays",
        Easy,
        "<p><strong>Finish.</strong> <code>stringify(value)</code> writes a value the way <code>JSON.stringify</code> does, for numbers, booleans, <code>null</code>, simple strings and arrays nested to any depth. Objects are not needed here. <code>stringify([1, \"a\", [true, null]])</code> returns <code>'[1,\"a\",[true,null]]'</code>.</p>
<p>Everything but arrays is written already. Fill in the TODO for arrays: write each item the same way, and write an item that is <code>undefined</code> or a function as <code>null</code>, as <code>JSON.stringify</code> does inside an array.</p>",
      ))
    _ -> Error(Nil)
  }
}

pub fn category() -> Category {
  Category(
    name,
    concept_list.all()
      |> list.filter(fn(concept) { concept.track == name })
      |> list.map(fn(concept) {
        Subcategory(concept.title, list.filter_map(concept.steps, problem_for))
      }),
  )
}

/// Where a concept step is played: this track, under its concept's title.
/// Empty when no concept on this track lists the stem.
pub fn ref_for(stem: String) -> Result(ProblemRef, Nil) {
  use concept <- result.try(
    list.find(concept_list.all(), fn(concept) {
      concept.track == name && list.contains(concept.steps, stem)
    }),
  )
  use found <- result.map(problem_for(stem))
  ProblemRef(name, concept.title, found.title)
}

/// A step's stem by where it is played on this track: its concept's title
/// (the group) and its own title. Error for anything else.
pub fn stem_of(group: String, title: String) -> Result(String, Nil) {
  use concept <- result.try(
    list.find(concept_list.all(), fn(concept) {
      concept.track == name && concept.title == group
    }),
  )
  list.find(concept.steps, fn(stem) {
    case problem_for(stem) {
      Ok(found) -> found.title == title
      Error(Nil) -> False
    }
  })
}

fn problem_for(stem: String) -> Result(problem.Problem, Nil) {
  case own_step(stem) {
    Ok(step) -> build(stem, step)
    Error(Nil) -> amplitude.by_stem(stem)
  }
}

fn build(stem: String, step: Step) -> Result(problem.Problem, Nil) {
  use embedded <- result.map(embedded_ts.by_stem(stem))
  Problem(
    title: step.title,
    prompt: step.prompt,
    prompt_html: True,
    approach: approaches.for_title(step.title),
    patterns: [],
    solutions: list.map(embedded.solutions, fn(s) {
      Solution(label: s.0, complexity: s.1, note: s.2, code: s.3)
    }),
    language: TypeScript,
    check: Some(embedded.check),
    quiz: option.None,
    board: option.None,
    difficulty: Some(step.difficulty),
  )
}
