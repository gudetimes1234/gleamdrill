//// TypeScript Fluency: fifteen short drills for getting JavaScript and
//// TypeScript syntax into your fingers before a live screen (tsk T382).
//// Each one is a small, realistic function built around one piece of
//// syntax that trips people up under time pressure: block scope, arrow
//// functions that destructure or return objects, sort comparators, spread
//// being shallow, Map versus a plain object, try/catch around JSON.parse.
//// They are meant to be retyped until they are automatic, as a warm-up.
////
//// The sources are ordinary TypeScript drills (drills/ts, stems `tsf*`)
//// with hand-written starters, so `make verify` runs every solution and
//// checks every starter fails. Prompts are trusted HTML written here.

import gleam/list
import gleam/option.{Some}
import gleam/result
import gleamdrill/content/problem.{
  type Category, Category, Easy, Problem, Solution, Subcategory, TypeScript,
}
import gleamdrill/content/problems/generated/approaches
import gleamdrill/content/problems/generated/embedded_ts

pub const name = "TypeScript Fluency"

type Drill {
  Drill(title: String, stem: String, prompt: String)
}

fn groups() -> List(#(String, List(Drill))) {
  [
    #("Variables and scope", [
      Drill(
        "Running Totals",
        "tsf01_running_totals",
        "<p>Write <code>runningTotals(nums)</code>: item <em>i</em> of the result is the sum of <code>nums[0]</code> through <code>nums[i]</code>. <code>[1, 2, 3]</code> gives <code>[1, 3, 6]</code>, and an empty list gives an empty list. Don't change <code>nums</code>.</p>
<p><strong>Practise:</strong> <code>let</code> for a value you reassign, <code>const</code> for one you don't, <code>for...of</code>, <code>push</code>. Then write it again as one <code>.map</code>.</p>",
      ),
      Drill(
        "Score Label",
        "tsf02_score_label",
        "<p>Write <code>label(score)</code> for a test score. It is <code>\"invalid\"</code> unless the score is a whole number from 0 to 100. Otherwise it is <code>\"fail\"</code> below 50, <code>\"pass\"</code> below 80, and <code>\"distinction\"</code> from 80 up.</p>
<p><strong>Practise:</strong> block scope. A <code>const</code> or <code>let</code> declared inside <code>{ }</code> stops existing at the <code>}</code>. Write it twice: once with <code>let result</code> declared before the <code>if</code> and assigned in each branch, and once with early <code>return</code>s.</p>",
      ),
      Drill(
        "Counter With Reset",
        "tsf03_counter",
        "<p>Write <code>makeCounter(start = 0, step = 1)</code>. It returns an object with three methods:</p>
<ul>
<li><code>next()</code> adds <code>step</code> and returns the new value.</li>
<li><code>peek()</code> returns the value without changing it.</li>
<li><code>reset()</code> puts it back to <code>start</code>.</li>
</ul>
<p>Two counters never share a value.</p>
<p><strong>Practise:</strong> closures and default parameters. Then write it again as a <code>class</code> with private <code>#fields</code>.</p>",
      ),
    ]),
    #("Functions", [
      Drill(
        "Grid Neighbors",
        "tsf04_grid_neighbors",
        "<p>Write <code>neighbors([x, y], width, height)</code>: the cells directly up, down, left and right of <code>[x, y]</code>, in that order, leaving out any that fall off the board. Row 0 is the top, so up is <code>y - 1</code>. On a 3&times;3 board, <code>[0, 0]</code> has two neighbours: <code>[[0, 1], [1, 0]]</code>.</p>
<p><strong>Practise:</strong> tuple types, destructuring in parameters (<code>([dx, dy]) =&gt;</code> needs the parentheses), a direction table like Snake's <code>DELTA</code>, and <code>map</code> then <code>filter</code>.</p>",
      ),
      Drill(
        "Describe User",
        "tsf05_describe_user",
        "<p>Write <code>describe(user)</code>, which turns <code>{ name, role, tags }</code> into one line such as <code>\"Ana (admin) #new #beta\"</code>.</p>
<ul>
<li>The name is trimmed, and a blank one becomes <code>anonymous</code>.</li>
<li>A missing role is <code>member</code>, but an empty-string role stays empty.</li>
<li>Missing <code>tags</code> means no tags.</li>
</ul>
<p><strong>Practise:</strong> destructuring an object parameter with defaults, template literals, and <code>??</code> vs <code>||</code>.</p>",
      ),
      Drill(
        "Rows to Records",
        "tsf06_rows_to_records",
        "<p>Write <code>toPlayers(rows)</code>. Each row is <code>[name, score]</code>. Turn it into <code>{ name, score, rank }</code>, where rank counts from 1 in row order. Rows with an empty name are skipped and don't use up a rank.</p>
<p><strong>Practise:</strong> returning an object from an arrow function (<code>=&gt; ({ ... })</code> needs the parentheses, or JavaScript reads the braces as a function body), shorthand properties, <code>map</code>'s index argument, and why <code>filter</code> comes before <code>map</code>.</p>",
      ),
    ]),
    #("Arrays", [
      Drill(
        "Top Scores",
        "tsf07_top_scores",
        "<p>Write <code>top(players, n)</code>: the <code>n</code> highest scores, highest first. Equal scores go in name order.</p>
<ul>
<li>An <code>n</code> bigger than the list gives everyone.</li>
<li>An <code>n</code> of 0 or less gives <code>[]</code>.</li>
<li>Don't reorder <code>players</code>.</li>
</ul>
<p><strong>Practise:</strong> <code>sort</code> with a comparator (without one, <code>[9, 10, 100].sort()</code> compares as strings); copying before you sort, because <code>sort</code> changes the array; and <code>slice</code>, including what a negative end does.</p>",
      ),
      Drill(
        "Order Summary",
        "tsf08_order_summary",
        "<p>Write <code>summarize(items)</code> for a shopping order. Prices are whole cents. Return:</p>
<ul>
<li><code>totalCents</code>: the sum of price &times; qty.</li>
<li><code>anyOutOfStock</code>: is any item not in stock?</li>
<li><code>allUnderTenDollars</code>: is every price below 1000 cents?</li>
<li><code>firstBulkSku</code>: the sku of the first item with qty of 10 or more, or <code>null</code>.</li>
<li><code>skus</code>: every sku, in order.</li>
</ul>
<p><strong>Practise:</strong> <code>reduce</code>, <code>some</code>, <code>every</code>, <code>find</code> with <code>?.</code> and <code>??</code>, and <code>map</code>. Check what each one does on an empty list.</p>",
      ),
      Drill(
        "Group By",
        "tsf09_group_by",
        "<p>Write <code>groupBy(items, keyOf)</code>. Call <code>keyOf</code> on each item and return an object mapping each key to the items that had it, in their original order. Keys appear in the order they were first seen. Any string can be a key, including <code>\"constructor\"</code>.</p>
<p><strong>Practise:</strong> a generic function (<code>&lt;T&gt;</code>), a callback parameter, <code>Record&lt;string, T[]&gt;</code>, and <code>Object.hasOwn</code>.</p>",
      ),
    ]),
    #("Objects and collections", [
      Drill(
        "Word Counts",
        "tsf10_word_counts",
        "<p>Write <code>wordCounts(text)</code>. Lowercase the text and take every run of letters a&ndash;z as a word. Return <code>[word, count]</code> pairs, most frequent first, with ties in alphabetical order. Every word counts, even <code>constructor</code>.</p>
<p><strong>Practise:</strong> <code>Map</code> (<code>get</code>, <code>set</code>), <code>?? 0</code> for a missing count, a regex <code>match</code> that can return <code>null</code>, and sorting pairs.</p>",
      ),
      Drill(
        "Dedupe and First Repeat",
        "tsf11_dedupe",
        "<p>Write two functions:</p>
<ul>
<li><code>dedupe(ids)</code> keeps the first copy of each id, in order: <code>a, b, a, c</code> gives <code>a, b, c</code>.</li>
<li><code>firstRepeat(ids)</code> returns the first id that turns up a second time, reading left to right, or <code>null</code>. In <code>a, b, b, a</code> that is <code>b</code>.</li>
</ul>
<p><strong>Practise:</strong> <code>Set</code> (<code>add</code>, <code>has</code>), <code>[...new Set(ids)]</code>, and returning early from a loop. Then the <code>indexOf</code> brute force, and its cost.</p>",
      ),
      Drill(
        "Merge Settings",
        "tsf12_merge_settings",
        "<p>Write <code>withOverrides(base, overrides)</code>. It returns new settings with the overrides laid on top.</p>
<ul>
<li><code>notifications</code> is merged one field at a time.</li>
<li>An override that is <code>undefined</code> leaves the base value alone.</li>
<li>The result must share no objects with <code>base</code>, and neither argument may change.</li>
</ul>
<p><strong>Practise:</strong> object spread and why it is only one level deep, <code>Partial&lt;T&gt;</code>, and <code>Object.entries</code> / <code>Object.fromEntries</code>.</p>",
      ),
    ]),
    #("Control flow and types", [
      Drill(
        "Next Light",
        "tsf13_next_light",
        "<p>A traffic light goes green &rarr; yellow &rarr; red &rarr; green. Write three functions:</p>
<ul>
<li><code>next(light)</code>: the colour that comes after <code>light</code>.</li>
<li><code>canGo(light)</code>: true only for green.</li>
<li><code>after(light, steps)</code>: the colour after that many changes. <code>steps</code> can be a billion, so don't loop that many times.</li>
</ul>
<p><strong>Practise:</strong> a union type, a <code>Record&lt;Light, Light&gt;</code> lookup table (like Snake's <code>OPPOSITE</code>), <code>switch</code>, and <code>%</code> for things that repeat.</p>",
      ),
      Drill(
        "Parse Command",
        "tsf14_parse_command",
        "<p>Write <code>parse(line)</code> for a tiny command language. Spaces at either end are ignored, and the command word can be any case.</p>
<ul>
<li><code>\"move 2 -1\"</code> gives <code>{ kind: \"move\", dx: 2, dy: -1 }</code>. It needs exactly two whole numbers.</li>
<li><code>\"say hello   world\"</code> gives <code>{ kind: \"say\", text: \"hello world\" }</code>: the words after <code>say</code>, joined by single spaces. It needs at least one word.</li>
<li><code>\"quit\"</code> gives <code>{ kind: \"quit\" }</code>, with nothing after it.</li>
</ul>
<p>Anything else throws an <code>Error</code>.</p>
<p><strong>Practise:</strong> rest destructuring (<code>const [word, ...args] = ...</code>), <code>switch</code>, a discriminated union, and <code>throw new Error(...)</code>.</p>",
      ),
      Drill(
        "Parse Config Safely",
        "tsf15_parse_config",
        "<p>Write <code>parseConfig(json)</code>. It returns <code>{ ok: true, config }</code> or <code>{ ok: false, error }</code> and never throws. Check in this order and report the first problem:</p>
<ul>
<li><code>\"invalid JSON\"</code>: the text doesn't parse.</li>
<li><code>\"not an object\"</code>: arrays, <code>null</code> and numbers don't count as objects.</li>
<li><code>\"bad host\"</code>: <code>host</code> must be a non-empty string. It defaults to <code>\"localhost\"</code>.</li>
<li><code>\"bad port\"</code>: <code>port</code> is required and must be a whole number from 1 to 65535.</li>
<li><code>\"bad debug\"</code>: <code>debug</code> must be a boolean. It defaults to <code>false</code>.</li>
</ul>
<p>Other fields are ignored.</p>
<p><strong>Practise:</strong> <code>try</code>/<code>catch</code> around <code>JSON.parse</code>, narrowing <code>unknown</code> with <code>typeof</code> and <code>Array.isArray</code>, a result union, and guard clauses.</p>",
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
    difficulty: Some(Easy),
  )
}
