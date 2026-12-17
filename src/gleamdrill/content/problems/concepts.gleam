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
        "<p><strong>Finish.</strong> <code>mergeTwoLists(list1, list2)</code> splices two sorted linked lists into one sorted list, reusing their nodes, and returns its head. The dummy node and the comparison are written. Fill in the two TODOs: one keeps <code>tail</code> where it belongs, the other deals with whatever is left once a list runs out.</p>",
      ))
    "cll03_fix_remove_nth" ->
      Ok(Step(
        "Fix: remove the nth node from the end, one node off",
        Medium,
        "<p><strong>Fix.</strong> <code>removeNthFromEnd(head, n)</code> removes the <code>n</code>th node from the end (<code>n = 1</code> is the tail) and returns the head, or the list unchanged when it is shorter than <code>n</code>. Two pointers walk with a fixed gap from a dummy node. It removes the wrong node, and crashes on some lists. Run it and check how far apart the pointers really are.</p>",
      ))
    "cll04_fix_cycle_check" ->
      Ok(Step(
        "Fix: cycle check that crashes at the end",
        Easy,
        "<p><strong>Fix.</strong> <code>hasCycle(head)</code> is true when following <code>next</code> comes back to a node already visited, and false when the list ends at <code>null</code>. A slow pointer takes one step and a fast one takes two. It finds every loop, but some plain lists crash it. Run it and look at what the fast pointer reads on its last move.</p>",
      ))
    // --- Binary search
    "cbs01_fix_never_ends" ->
      Ok(Step(
        "Fix: binary search that never ends",
        Easy,
        "<p><strong>Fix.</strong> <code>search(nums, target)</code> returns the index of <code>target</code> in <code>nums</code>, sorted ascending with no repeats, or <code>-1</code>. It finds some targets, and on others the loop never stops (the harness stops it after 10000 reads). Run it, look at which cases hang, and work out why the range stops getting smaller.</p>",
      ))
    "cbs02_fix_misses_last" ->
      Ok(Step(
        "Fix: binary search that misses the last candidate",
        Easy,
        "<p><strong>Fix.</strong> <code>search(nums, target)</code> returns the index of <code>target</code> in <code>nums</code>, sorted ascending with no repeats, or <code>-1</code>. <code>left</code> and <code>right</code> are both indexes not yet ruled out. It misses targets that are there, including the only item of a one-item list. Run it and decide what a range with one index left should do.</p>",
      ))
    "cbs03_finish_first_position" ->
      Ok(Step(
        "Finish: first position of a target",
        Easy,
        "<p><strong>Finish.</strong> <code>firstPosition(nums, target)</code> returns the index of the first copy of <code>target</code> in <code>nums</code>, sorted ascending with repeats allowed, or <code>-1</code>. The range starts as <code>[0, nums.length)</code>, with <code>right</code> one past the end, and the loop stops when it is empty. Fill in the two TODOs so the range shrinks every time without ever losing the answer.</p>",
      ))
    "cbs04_fix_insert_position" ->
      Ok(Step(
        "Fix: search insert position, one short",
        Easy,
        "<p><strong>Fix.</strong> <code>searchInsert(nums, target)</code> returns the index of <code>target</code> in <code>nums</code>, sorted ascending with no repeats, or the index where it would go to keep <code>nums</code> sorted. The answer can be anything from <code>0</code> to <code>nums.length</code>. One kind of target comes back one index too early. Run it and check that every possible answer is inside the starting range.</p>",
      ))
    "cbs05_finish_min_rotated" ->
      Ok(Step(
        "Finish: minimum of a rotated sorted array",
        Medium,
        "<p><strong>Finish.</strong> <code>findMin(nums)</code> returns the smallest value of a sorted array with no repeats that was rotated, so <code>[0, 1, 2, 4, 5, 6, 7]</code> may arrive as <code>[4, 5, 6, 7, 0, 1, 2]</code>, in O(log n) time. Comparing <code>nums[mid]</code> with <code>nums[right]</code> tells you which side of the drop <code>mid</code> is on. Fill in the two TODOs.</p>",
      ))
    "cbs06_fix_search_rotated" ->
      Ok(Step(
        "Fix: search a rotated array that discards the wrong half",
        Medium,
        "<p><strong>Fix.</strong> <code>search(nums, target)</code> finds <code>target</code> in a sorted array with no repeats that was rotated, or returns <code>-1</code>. At each step one half around <code>mid</code> is sorted: search it if <code>target</code> is inside it, and the other half if not. On some short ranges it picks the wrong half and throws the target away. Run it and look at what happens when <code>left</code> and <code>mid</code> are the same index.</p>",
      ))
    "cbs07_finish_koko" ->
      Ok(Step(
        "Finish: Koko eating bananas, binary search on the answer",
        Medium,
        "<p><strong>Finish.</strong> Koko eats from <code>piles</code> of bananas at a fixed speed: each hour she picks one pile and eats up to that many bananas from it. <code>minEatingSpeed(piles, h)</code> returns the slowest whole speed that finishes every pile within <code>h</code> hours. The search runs over speeds, from 1 to the biggest pile, and <code>hours</code> is written. Fill in the two TODOs: what does a fast-enough speed tell you, and what does a too-slow one?</p>",
      ))
    // --- Tree traversal
    "ctr01_fix_invert_tree" ->
      Ok(Step(
        "Fix: invert a binary tree that loses a child",
        Easy,
        "<p><strong>Fix.</strong> <code>invertTree(root)</code> mirrors a binary tree in place, swapping the left and right child of every node, and returns the root. The tree it gives back has the same subtree on both sides. Run it, compare the levels it prints with the expected ones, and find the child that gets overwritten before it is used.</p>",
      ))
    "ctr02_fix_max_depth" ->
      Ok(Step(
        "Fix: maximum depth with the wrong base case",
        Easy,
        "<p><strong>Fix.</strong> <code>maxDepth(root)</code> returns the number of nodes on the longest path from the root down to a leaf, and <code>0</code> for an empty tree. It works on full trees and crashes on others. Run it and decide which tree is the smallest one the recursion has to answer.</p>",
      ))
    "ctr03_finish_depth_by_levels" ->
      Ok(Step(
        "Finish: maximum depth, one level at a time",
        Easy,
        "<p><strong>Finish.</strong> <code>maxDepth(root)</code> returns the number of levels in a binary tree without recursion: it holds one whole level in an array, counts it, and builds the next level from it. Every tree comes back as depth 1. Fill in the TODO that builds the next level.</p>",
      ))
    "ctr04_fix_same_tree" ->
      Ok(Step(
        "Fix: same tree that says yes too often",
        Easy,
        "<p><strong>Fix.</strong> <code>isSameTree(p, q)</code> is true when two binary trees have the same shape and the same value in every node. It says the trees match when one has a node the other lacks. Run it and look at what it answers when only one side is empty.</p>",
      ))
    "ctr05_finish_level_order" ->
      Ok(Step(
        "Finish: level order traversal",
        Easy,
        "<p><strong>Finish.</strong> <code>levelOrder(root)</code> returns a binary tree's values level by level, left to right: <code>[[3], [9, 20], [15, 7]]</code>. The queue holds nodes still to visit, and <code>size</code>, read before the inner loop, says how many belong to this level. Fill in the TODO so the next level is waiting when this one is done.</p>",
      ))
    "ctr06_fix_validate_bst" ->
      Ok(Step(
        "Fix: validate a BST that forgets an ancestor",
        Medium,
        "<p><strong>Fix.</strong> <code>isValidBST(root)</code> is true when every value in a node's left subtree is smaller than the node and every value in its right subtree is bigger, with no equal values. <code>within</code> carries the range the ancestors allow. It accepts trees where a node deep on the right is smaller than an ancestor above it. Run it and check what range each recursive call passes down.</p>",
      ))
    "ctr07_finish_lca_bst" ->
      Ok(Step(
        "Finish: lowest common ancestor in a BST",
        Medium,
        "<p><strong>Finish.</strong> <code>lowestCommonAncestor(root, p, q)</code> returns the value of the deepest node that has both <code>p</code> and <code>q</code> in its subtree, in a binary search tree that holds both. A node counts as part of its own subtree. Use the ordering, not a search for either value. Fill in the two TODOs.</p>",
      ))
    // --- Snake
    "csn01_fix_move_mutates" ->
      Ok(Step(
        "Fix: snake move that changes the game it was given",
        Easy,
        "<p><strong>Fix.</strong> <code>move(game)</code> runs one tick of a snake game in <code>game.dir</code> and returns the new game. Walls, food and growth all follow the rules, but the game you pass in is different afterwards, and cases that share a snake start failing in odd ways. Run it and find the array that is changed in place.</p>",
      ))
    "csn02_fix_step_reverse" ->
      Ok(Step(
        "Fix: snake step that stops on a reverse",
        Easy,
        "<p><strong>Fix.</strong> <code>createGame</code> starts a snake game and <code>step(game, dir)</code> returns the next state. A turn straight back the way the snake is heading must be ignored, and the snake keeps going. Here the snake stands still instead. Run it and make a reversed turn behave like no turn at all.</p>",
      ))
    "csn03_finish_step_bite" ->
      Ok(Step(
        "Finish: snake step that knows when it bites itself",
        Medium,
        "<p><strong>Finish.</strong> <code>createGame</code> starts a snake game and <code>step(game, dir)</code> returns the next state. Everything works except running into your own body, which must set <code>status</code> to <code>\"dead\"</code> and leave the snake where it was. Chasing your own tail is legal unless the snake is eating on that tick. Fill in the TODO.</p>",
      ))
    // --- Trees and cycles
    "cty01_finish_reports_map" ->
      Ok(Step(
        "Finish: a map from each manager to their reports",
        Easy,
        "<p><strong>Finish.</strong> <code>reportsByManager(rows)</code> turns a flat list of <code>{ id, managerId }</code> rows into a <code>Map</code> from every employee's id to the ids of their direct reports, in list order. Everyone gets an entry, <code>[]</code> when nobody reports to them. <code>managerId</code> is <code>null</code> at the top, and a <code>managerId</code> that names nobody also counts as the top. Every list is set up already. Fill in the TODO that puts each employee on their manager's list, and make sure the top doesn't crash it.</p>",
      ))
    "cty02_fix_self_manager" ->
      Ok(Step(
        "Fix: manager cycle check that misses the shortest loop",
        Easy,
        "<p><strong>Fix.</strong> <code>hasCycle(rows)</code> is true when some employee, walking up from manager to manager, comes back to someone already on the walk. Rows are <code>{ id, managerId }</code>; <code>managerId</code> is <code>null</code> at the top, and a <code>managerId</code> that names nobody also counts as the top. It finds loops of two or more people and misses others. Run it, look at the rows of the cases that fail, and check every way the walk can stop.</p>",
      ))
    "cty03_finish_headcount" ->
      Ok(Step(
        "Finish: headcount below every manager",
        Easy,
        "<p><strong>Finish.</strong> An org chart is a tree of <code>{ id, reports }</code> nodes. <code>headcount(root)</code> returns a <code>Map</code> from every id to the number of people below them: their reports, their reports' reports, and so on down. Someone with no reports has <code>0</code>. The helper <code>count(employee)</code> returns the size of an employee's whole subtree, the employee included. Fill in the two TODOs: one grows <code>size</code> from the reports, the other records the answer for this employee.</p>",
      ))
    // --- Recursion over values
    "crv01_finish_type_of" ->
      Ok(Step(
        "Finish: tell null, arrays and objects apart",
        Easy,
        "<p><strong>Finish.</strong> <code>typeOf(value)</code> names the kind of a JSON-like value: <code>\"null\"</code>, <code>\"array\"</code>, <code>\"object\"</code>, <code>\"string\"</code>, <code>\"number\"</code> or <code>\"boolean\"</code>. <code>typeof</code> on its own says <code>\"object\"</code> for three of those. Fill in the two TODOs so each of them gets its own name, without turning <code>0</code>, <code>\"\"</code> or <code>false</code> into something else.</p>",
      ))
    "crv02_fix_count_leaves" ->
      Ok(Step(
        "Fix: count every plain value, however deep",
        Easy,
        "<p><strong>Fix.</strong> <code>countLeaves(value)</code> counts the plain values inside a JSON-like value: every string, number, boolean and <code>null</code>, however deep it sits in objects and arrays. An empty object or array holds none. It uses <code>typeOf</code> from the step before. It is right for objects of plain values and wrong for others. Run it, compare the cases that pass with those that fail, and check which kinds of value the recursion opens.</p>",
      ))
    "crv03_finish_stringify_arrays" ->
      Ok(Step(
        "Finish: stringify for arrays",
        Easy,
        "<p><strong>Finish.</strong> <code>stringify(value)</code> writes a value the way <code>JSON.stringify</code> does, for numbers, booleans, <code>null</code>, simple strings and arrays nested to any depth. Objects come in a later step. Everything but arrays is written already. Fill in the TODO for arrays: an item that is <code>undefined</code> or a function is written as <code>null</code>, as JSON.stringify does inside an array.</p>",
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
