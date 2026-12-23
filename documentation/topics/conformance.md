<!--
SPDX-FileCopyrightText: 2026 Luke Galea

SPDX-License-Identifier: MIT
-->

# Conformance and DMN revisions

## The harness

`priv/tck/` is the [DMN TCK](https://github.com/dmn-tck/tck) corpus, vendored unmodified at a
pinned commit — 146 test groups across compliance levels 2 and 3, 3,495 asserted result
nodes. See `priv/tck/ATTRIBUTION.md`; the corpus is share-alike licensed and hash-guarded.

```bash
mix ash_decisions.tck            # run the corpus and gate on the result
mix ash_decisions.tck --failures # list everything that did not pass, grouped by cause
mix ash_decisions.tck --downgrade # same run against DMN 1.3, the revision dmn-js writes
mix ash_decisions.tck.verify     # prove the vendored corpus is unmodified
```

The run reports four outcomes rather than a single pass rate, because a conformance number is
only useful if it separates *the engine got the wrong answer* from *we never asked*:

| Outcome | Meaning |
|---|---|
| `passed` | The result matched the expectation. |
| `failed` | The engine answered, and answered wrong. **This is the number that matters.** |
| `model_error` | The model would not load or validate, so nothing in it was evaluated. |
| `harness_error` | *This* code could not read the expectation file. Ours to fix. |

`AshDecisions.Tck.ExpectedFailures` lists every group that does not pass and why. The task
fails if something fails that is not listed — and **also** if something listed starts
passing, so the list can only shrink.

The groups that do not pass today are external Java functions (refused on purpose: a model that
reaches into `java.lang.Math` is tenant-authored code execution), an engine validator stricter than
the schema, last-digit disagreement in exponentiation, and one decision-service result shape.

## The DMN revision gap, and how it is closed

Two halves of the toolchain disagree about which DMN they speak:

- **`dmn-js`**, the bpmn.io modeller and the only serious browser DMN editor, has emitted
  **DMN 1.3** since its 8.0.0 release and still does at 17.x.
- **`boxic_dmn`**, the engine, loads **DMN 1.5** and refuses anything else with
  `:dmn_version_mismatch`.

So a document drawn in the designer is rejected by the engine that has to run it.
`AshDecisions.Dmn.Profile` closes that on the way *into* the engine by rewriting the MODEL and
FEEL namespace URIs, and nothing else — no element added, removed, renamed or reordered. The
stored document is never touched, because `content_hash` is what says a snapshot and a
document belong together.

The vendored corpus is entirely DMN 1.5, so `mix ash_decisions.tck --downgrade` rewrites every model to the 1.3 namespaces first
and re-runs the whole suite, which checks that the rewrite changes no answers. CI does not run
the TCK tasks: run them yourself.

The conformance run is a statement about DMN 1.5 documents: that is what upstream ships.
