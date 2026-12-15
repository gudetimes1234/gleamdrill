//// Amplitude Tech Screen: six TypeScript drills for one interview (tsk
//// T252), written for studying locally with `make dev`. The screen is about
//// sixty minutes in your own editor, often "fix and finish" a small program,
//// graded on edge cases and clean code. Snake, the schema validator, the
//// employee tree and its cycle follow-up, and stringify are questions
//// candidates report; the feature gate is a guess at the Statsig team's
//// domain.
////
//// The sources are ordinary TypeScript drills (drills/ts, stems `amp*`), so
//// `make verify` runs every solution, and Snake's buggy starter lives in
//// drills/ts/starters/. Prompts are trusted HTML written here.

import gleam/list
import gleam/option.{Some}
import gleam/result
import gleamdrill/content/problem.{
  type Category, type Difficulty, Category, Hard, Medium, Problem, Solution,
  Subcategory, TypeScript,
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
