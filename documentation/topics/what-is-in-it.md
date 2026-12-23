<!--
SPDX-FileCopyrightText: 2026 Luke Galea

SPDX-License-Identifier: MIT
-->

# What is in the package

- **`AshDecisions.Resources.Definition`** — versioned DMN definitions with a
  `draft → published → retired` lifecycle, at most one draft per key, a publish that
  refuses to run over a compile error, and `discard/2`, which deletes a draft and nothing else.
- **`AshDecisions.Resources.Evaluation`** — an append-only row per invoked decision: inputs,
  outputs, which rules matched, how long it took, and the failure when there was one. The
  evaluator writes it when the caller passes `evaluation_resource:`.
- **`AshDecisions.Compiler`** — DMN in, immutable JSON snapshot out, with an explicit list of
  constructs it refuses by element id rather than skipping quietly.
- **`AshDecisions.Verifier`** — publish-time verification over the compiled snapshot: it lowers
  every decision table input entry into a constraint (which is also the first time input entries
  are parsed at all — a typo in a cell is now a publish blocker, not a runtime surprise), then
  proves what it can about a table and records what it could not. Proved: overlapping rules
  under `UNIQUE`/`ANY`, gaps in the input space, rules that can never fire, `FIRST` rules an
  earlier rule subsumes. Could not be decided: an `:opaque` cell, an untyped column, a product
  past the region cap — recorded as first-class obligations, never reported as clean and never
  blocking a publish. Only error-severity findings stop publication.
- **`AshDecisions.Feel`** — the single module that touches the FEEL engine, with a killed-process
  timeout and size and depth bounds on every tenant-authored expression.
- **`AshDecisions.Engine`** — loads the engine's code once per VM before an evaluation's
  timeout starts, so in interactive mode (`mix test`) a module's first load is not counted
  against the decision.
- **`AshDecisions.Scope`** and the generated authorization bypass, tenancy via `tenant?: true`,
  and `:base` for sitting on a host application's base resource.
- **`AshDecisions.Web.EditorLive`** — the dmn-js editor as a `use` macro.
- **`AshDecisions.Diff`** — what changed between two versions, compared over the compiled
  snapshot rather than the XML, as plain change maps a host can render or store.
- **`AshDecisions.Trial`** and **`AshDecisions.Web.TryLive`** — try a draft or any published
  version against sample inputs before relying on it, and see the answer and which rules
  matched. A trial records nothing, and it reads versions as the signed-in actor through the
  host's own read policy, never through the engine bypass.
- **`AshDecisions.Replay`** — what a candidate version would have decided on the decision's
  recorded cases: each recorded `Evaluation` is re-run against the candidate and its answer
  and matched rules compared with the record. A case counts only when re-running it on the
  version it was recorded under reproduces the record. `compare/4` does the same over input
  sets the host builds, for a decision that records nothing. The trial page shows it under
  "Against recorded cases".
- **`AshDecisions.BandTable`** — takes a finished two-band DMN document, checks that it is a band table,
  and drafts or publishes it.
- **`AshDecisions.Induction.{Space,Proposers,Scorer}`** — the decision-table side of
  `ash_induction`'s search: candidate tables, judged by the same engine that runs them.

Both LiveViews take a `gettext:` option, the host's Gettext backend; their messages ship in
`priv/gettext/ash_decisions.pot` (see `AshDecisions.Web.L10n`).

## The engine is adopted, not written

The DMN and FEEL implementation is [Boxic](https://github.com/koenusz/boxic) —
`boxic_dmn` and `boxic_feel`, both Apache-2.0. `boxic_feel` comes from Hex; `boxic_dmn` is
pinned to a fork (`lukegalea/boxic_dmn`) that adds `Boxic.DMN.evaluate_with_trace/3`, so an
evaluation can record which rules matched, and changes nothing else.

What this package adds is what the engine does not have: versioned immutable definitions,
multitenancy, authorization, the evaluation record, publish-time verification and the dmn-js
designer.

## The trial page

```elixir
defmodule MyAppWeb.Decisions.TryLive do
  use AshDecisions.Web.TryLive,
    domain: MyApp.Decisions,
    actor: {MyAppWeb.Decisions.Helpers, :current_actor, []},
    gettext: MyAppWeb.Gettext
end

# router, inside the live_session that assigns :current_user and :current_tenant
live "/decisions/:key/try", MyAppWeb.Decisions.TryLive
```

The host keeps the route, the layout and the link from its catalogue. The page is styled by
`priv/js/ash_decisions.css`, which the editor hook imports; a host that shows the trial page
without loading the editor imports that stylesheet itself.
