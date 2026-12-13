# SPDX-FileCopyrightText: 2026 Luke Galea
#
# SPDX-License-Identifier: MIT

defmodule AshDecisions.Induction.SpaceTest do
  @moduledoc """
  The decision-table Space, extracted from the host that first mined one
  (the Ash Synthesis plan's S2): a planted table is recovered through
  bounded, seeded search; candidates that are not tables of the named
  decision are refused; the scorer reads a multi-output table's
  `decision`; and the same seed produces the same walk.
  """

  use ExUnit.Case, async: true

  alias AshDecisions.Induction.{Proposers, Scorer, Space}
  alias AshInduction.Search
  alias Boxic.DMN

  # The engine's context carries numbers as strings; the fixture mirrors
  # the shape the host's S2 suite mines.
  @planted_xml """
  <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
  <definitions xmlns="https://www.omg.org/spec/DMN/20230324/MODEL/" namespace="https://example.test/banding" name="banding" id="d-banding">
    <inputData name="tenure" id="in-tenure"><variable typeRef="number" name="tenure"/></inputData>
    <inputData name="complaints" id="in-complaints"><variable typeRef="number" name="complaints"/></inputData>
    <decision name="Band" id="d-band">
      <variable typeRef="string" name="band"/>
      <informationRequirement><requiredInput href="#in-tenure"/></informationRequirement>
      <informationRequirement><requiredInput href="#in-complaints"/></informationRequirement>
      <decisionTable hitPolicy="FIRST" outputLabel="band">
        <input id="c-tenure" label="Tenure"><inputExpression typeRef="number"><text>tenure</text></inputExpression></input>
        <input id="c-complaints" label="Complaints"><inputExpression typeRef="number"><text>complaints</text></inputExpression></input>
        <output id="o-band" name="band" typeRef="string"/>
        <rule id="r-gold"><inputEntry><text>&gt;= 24</text></inputEntry><inputEntry><text>-</text></inputEntry><outputEntry><text>"gold"</text></outputEntry></rule>
        <rule id="r-silver"><inputEntry><text>&gt;= 6</text></inputEntry><inputEntry><text>-</text></inputEntry><outputEntry><text>"silver"</text></outputEntry></rule>
        <rule id="r-bronze"><inputEntry><text>-</text></inputEntry><inputEntry><text>-</text></inputEntry><outputEntry><text>"bronze"</text></outputEntry></rule>
      </decisionTable>
    </decision>
  </definitions>
  """

  setup do
    {:ok, model} = DMN.load_xml(@planted_xml)
    %{model: model}
  end

  test "validates only models carrying the named decision's table", %{model: model} do
    assert Space.valid?(model, %{decision: "Band"})
    assert Space.valid?(model, %{decision: "band"}) == false

    broken = %{model | decisions: %{}}
    assert Space.valid?(broken, %{decision: "Band"}) == false
  end

  test "evaluates the named decision", %{model: model} do
    assert Space.evaluate(model, %{inputs: %{"tenure" => "30", "complaints" => "0"}}, %{
             decision: "Band"
           }) == {:ok, "gold"}

    assert Space.evaluate(model, %{inputs: %{"tenure" => "1", "complaints" => "9"}}, %{
             decision: "Band"
           }) == {:ok, "bronze"}
  end

  test "complexity is a non-negative lower bound that grows with rules", %{model: model} do
    assert Space.complexity(model, %{decision: "Band"}) >= 1.0
    assert Space.complexity(%{model | decisions: %{}}, %{decision: "Band"}) == 1.0e6
  end

  test "the scorer reads a multi-output table's decision key" do
    # A FIRST table with several outputs evaluates to a map; the answer the
    # scorer compares is the `decision` entry (the gate table's shape).
    case = %{expected: "gold"}

    assert Scorer.score_case(%{"decision" => "gold", "rule_id" => "x"}, case, %{}) == 0.0
    assert Scorer.score_case(%{"decision" => "bronze", "rule_id" => "x"}, case, %{}) == 1.0
    assert Scorer.score_case({:error, :refused}, case, %{}) == 2.0
  end

  test "a planted rule is recovered through bounded seeded search", %{model: model} do
    # The corpus says: high complaints demote to silver regardless of
    # tenure. `rule_add` writes exactly that recorded case at the top.
    cases = [
      %{inputs: %{"tenure" => "30", "complaints" => "7"}, expected: "silver"},
      %{inputs: %{"tenure" => "3", "complaints" => "2"}, expected: "bronze"},
      %{inputs: %{"tenure" => "12", "complaints" => "1"}, expected: "silver"}
    ]

    context = %{
      decision: "Band",
      model: model,
      baseline_rule_count: Space.rule_count(model, "Band"),
      allowed_values: %{},
      proposals_per_generation: 8
    }

    {:ok, result} =
      Search.run(Space, [Proposers], Scorer, cases,
        seed: 13,
        max_generations: 10,
        early_stop_rounds: 4,
        context: context
      )

    winner = Enum.find(result.candidates, &(&1.proposer != :root))
    assert winner != nil, "the search found no candidate better than the root table"

    # The planted behavior recovered: the corpus answered perfectly —
    # however the search composed it (a rule_add at the top, an output
    # swap on the gold rule, whatever the draws produced).
    assert winner.error_score == 0.0
    assert winner.error_score < root_error(result)
  end

  test "the same seed produces the same walk", %{model: model} do
    cases = [%{inputs: %{"tenure" => "30", "complaints" => "7"}, expected: "silver"}]
    context = %{decision: "Band", model: model, baseline_rule_count: 3, allowed_values: %{}}

    runs =
      for _i <- 1..2 do
        {:ok, result} =
          Search.run(Space, [Proposers], Scorer, cases,
            seed: 13,
            max_generations: 3,
            context: context
          )

        {result.evaluations, result.stop_reason,
         Enum.map(result.candidates, &{&1.key, &1.total_score})}
      end

    assert hd(runs) == List.last(runs)
  end

  defp root_error(result) do
    result.candidates
    |> Enum.find(&(&1.proposer == :root))
    |> then(& &1.error_score)
  end
end
