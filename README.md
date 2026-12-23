<!--
SPDX-FileCopyrightText: 2026 Luke Galea

SPDX-License-Identifier: MIT
-->

# AshDecisions

<!-- package-card:overview:start -->

DMN decisions as versioned Ash resources: a DMN document compiled and verified into an immutable snapshot, evaluated by a native FEEL engine, with a dmn-js designer.

- **Status:** early. 0.x and git only. Requires `ash_induction`, which is source-available, not open source.
- **On the [spectrum](https://github.com/lukegalea/ash_enterprise/blob/main/docs/manifesto/08-models-observe-declarations-decide.md#the-spectrum):** a rule, a decision table or a constraint. A decision table answers from its inputs. It never acts, validates or authorizes.
- **Where it fits:** [the domain map](https://github.com/lukegalea/ash_enterprise/blob/main/docs/DOMAIN-MAP.md).

<!-- package-card:overview:end -->

## The idea in thirty seconds

Declare the two resources in your own domain. Add your own policies to them.

```elixir
defmodule MyApp.Decisions.Definition do
  use AshDecisions.Resources.Definition,
    domain: MyApp.Decisions,
    repo: MyApp.Repo
end

defmodule MyApp.Decisions.Evaluation do
  use AshDecisions.Resources.Evaluation,
    domain: MyApp.Decisions,
    repo: MyApp.Repo,
    definition: MyApp.Decisions.Definition
end
```

Store a DMN document as a draft, publish it, and ask it a question:

```elixir
# The document: test/fixtures/discount.dmn
definition = MyApp.Decisions.Definition.create!(%{key: "discount", name: "Discount", xml: xml})
published = MyApp.Decisions.Definition.publish!(definition)

{:ok, result} =
  AshDecisions.Evaluator.evaluate(
    published,
    %{"orderTotal" => 500, "customerTier" => "gold"},
    evaluation_resource: MyApp.Decisions.Evaluation
  )

result.outputs          #=> the discount, as a Decimal (0.10)
result.matched_rule_ids #=> the rules that fired
```

## When to use it

Use it for a rule that changes on a business timescale, is written by people who do not deploy, and
needs an answer to "which version decided this case". A decision answers a question. It never acts,
validates or authorizes: the caller does that.

## Installation

Not yet on Hex. As a git dependency:

```elixir
defp deps do
  [
    {:ash_decisions, github: "lukegalea/ash_decisions"}
  ]
end
```

- **It requires `ash_induction`, which is source-available, not open source.** Read
  [Licence](#licence) before you install.
- `ash_decisions` pins `ash_induction` to a commit. If your project also names it, or another dependency
  names it without that commit (`ash_mdm` does, as an optional dependency), add
  `{:ash_induction, github: "lukegalea/ash_induction", override: true}`.
- Elixir 1.20 or later, and Postgres (CI runs 16).
- The generated resources carry policies, so your application needs a SAT solver such as `simple_sat`.
- `libxml2`: the engine validates documents by running `xmllint`. Without it on `PATH`, no model
  loads.
- `boxic_dmn` comes from a fork on GitHub, pinned by commit. Mix fetches it for you.
- Generate the migrations for your two resources with `mix ash.codegen`.
- For the editor, add `dmn-js` to your `assets/package.json` and register
  [the hook](documentation/topics/editor-hook.md).

## Works with

<!-- package-card:works-with:start -->

| With | You get | How it arrives | Where they join |
|---|---|---|---|
| `ash_induction` | Search for candidate decision tables from recorded cases, for a person to review. | required dependency | [code](lib/ash_decisions/induction/space.ex) |
| `ash_bpmn` | A business rule task picks a decision and routes on its answer, through a resolver the host writes. | joined by the host, or by the other package | [code](lib/ash_decisions/catalogue.ex) |
| `ash_judgments` | A generated evidence band table lands as a decision: checked, then drafted or published. | joined by the host, or by the other package | [code](lib/ash_decisions/band_table.ex) |
| `ash_compliance` | Separation-of-duties rules evaluated as decisions. | joined by the host, or by the other package | [code](lib/ash_decisions/evaluator.ex) |
| `ash_agent_tools` | Coding agents that list your decisions and try one against inputs without recording anything. | development and tests | [code](lib/ash_decisions/catalogue.ex) |

<!-- package-card:works-with:end -->

## What it adds

<!-- package-card:surfaces:start -->

| Surface | Kind |
|---|---|
| [`AshDecisions.Resources.Definition`, `Evaluation`](lib/ash_decisions/resources/definition.ex) | resource macros: versioned definitions and the evaluation record |
| [`AshDecisions.Evaluator.evaluate/3`](lib/ash_decisions/evaluator.ex) | function: run a decision |
| [`AshDecisions.Compiler`, `Verifier`](lib/ash_decisions/verifier.ex) | publish-time compile and table checks |
| [`AshDecisions.Diff`, `Replay`](lib/ash_decisions/replay.ex) | what a new version changes |
| [`AshDecisions.Web.EditorLive`, `TryLive`](lib/ash_decisions/web/editor_live.ex) | LiveViews: the dmn-js editor and a trial page |
| [`mix ash_decisions.tck`](lib/mix/tasks/ash_decisions.tck.ex) | mix task: the DMN conformance run |

<!-- package-card:surfaces:end -->

## See it working

<!-- package-card:journeys:start -->

- [Read an uncertain judgment](https://github.com/lukegalea/ash_enterprise/blob/main/docs/journeys/en/read_an_uncertain_judgment.md)

A worked example that CI runs: [`test/ash_decisions/resources_test.exs`](test/ash_decisions/resources_test.exs).

<!-- package-card:journeys:end -->

## What it does not do

<!-- package-card:limits:start -->

- It requires `ash_induction`, so an organisation needs a written licence for that package before it can use this one.
- `OUTPUT ORDER` and `RULE ORDER` hit policies, business knowledge models and decision services are refused.
- It compiles decision tables and literal expressions. Other boxed expressions are refused.
- Publish-time checks cannot decide every table. What they cannot decide is recorded and does not block a publish.
- It needs `xmllint` (`libxml2`) at run time.
- DMN 1.3 documents, which `dmn-js` writes, have their namespaces rewritten to 1.5 before the engine loads them.
- The editor needs `dmn-js` in the host's assets. `dmn-js` is under the bpmn.io licence, which requires its watermark to stay visible.

<!-- package-card:limits:end -->

## Guides

- [What is in the package](documentation/topics/what-is-in-it.md): each part, the engine and the trial page.
- [Conformance and DMN revisions](documentation/topics/conformance.md): the TCK run and why DMN 1.3 works.
- [The editor hook](documentation/topics/editor-hook.md): wiring `AshDecisionsEditor`.
- [Usage rules](usage-rules.md): the rules for working with the package.
- [Lesson 19 of the tutorial](https://github.com/lukegalea/ash_enterprise/blob/main/tutorial/19_decisions.livemd):
  decisions in a running application.

## Contributing

Agents: read [AGENTS.md](AGENTS.md) before you change this repository. It links the agent constitution (`AGENT_PRINCIPLES.md`).

## Licence

This package's own code is MIT. The vendored TCK corpus keeps its own terms: see
`priv/tck/ATTRIBUTION.md`.

**It cannot be used on MIT terms alone.** It requires
[`ash_induction`](https://github.com/lukegalea/ash_induction), which is under the
[Individual Use Licence 1.0](https://github.com/lukegalea/ash_induction/blob/main/LICENSES/LicenseRef-Individual-Use-1.0.txt),
a source-available licence that is not open source. In short:

- An individual, acting only for themselves, may use it for personal study, evaluation, education or
  research. Not in production, and not on data about other real people.
- An organisation, or anyone acting for one, may read and study the source. To use it, it needs a
  separate written licence.
- Depending on it through another package does not take you outside these terms.

The licence text decides, not this summary.
