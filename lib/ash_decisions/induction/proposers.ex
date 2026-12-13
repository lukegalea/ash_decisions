# SPDX-FileCopyrightText: 2026 Luke Galea
#
# SPDX-License-Identifier: MIT

defmodule AshDecisions.Induction.Proposers do
  @moduledoc """
  The bounded, pure proposers for the decision-table Space (the plan's
  "monkeys", written against the declared vocabulary: the table's own
  clauses and rules).

  Each generation this proposer draws parents and cases from the rng and
  applies guarded edits — the same edits `Boxic.DMN.Authoring.DecisionTable`
  performs when a person edits a table:

    * `rule_add` — the counterexample move: a recorded case the current
      table answers wrongly becomes a new rule at the TOP of a FIRST-hit
      table, its conditions equalities on exactly the recorded inputs and
      its output exactly the recorded answer. The rule is as narrow as the
      evidence; generalizing it further is a person's edit, not the
      search's guess.
    * `output_swap` — one rule's output literal becomes another value from
      the context's allow-list.
    * `input_swap` — one rule's input literal becomes another value from
      the context's allow-list (`allowed_values.by_input`).
    * `rule_drop` — one rule is removed; never the last, because a table
      with no rules answers nothing and the honest reading of "no rules" is
      a person's edit, not a search result.

  Nothing writes a file, shells out, or reads a clock: every edit is a pure
  function of the parent model and the rng state, and the rng state comes
  back threaded. A draw that cannot change the table proposes nothing
  rather than a duplicate — the search deduplicates by canonical key
  anyway.
  """

  @behaviour AshInduction.Proposer

  alias AshDecisions.Induction.Space
  alias Boxic.DMN
  alias Boxic.DMN.Authoring.DecisionTable
  alias Boxic.DMN.Model

  @impl true
  def name, do: :dmn_edits

  @impl true
  def propose([], _cases, _context, rng), do: {[], rng}

  def propose(parents, cases, context, rng) do
    limit = context[:proposals_per_generation] || 8
    decision = context.decision
    allowed = context[:allowed_values] || %{}

    # The search hands back CandidateResult wrappers; the edits want models.
    models =
      Enum.map(parents, fn
        %{candidate: model} -> model
        other -> other
      end)

    Enum.map_reduce(1..limit, rng, fn _i, rng ->
      {parent, rng} = draw(models, rng)
      {kind, rng} = draw([:rule_add, :output_swap, :input_swap, :rule_drop], rng)
      apply_edit(parent, kind, cases, allowed, decision, rng)
    end)
    |> then(fn {candidates, rng} -> {Enum.reject(candidates, &is_nil/1), rng} end)
  end

  # One guarded edit, or nil when the draw cannot change the table.

  defp apply_edit(parent, :rule_add, cases, _allowed, decision, rng) do
    case Space.table(parent, decision) do
      nil ->
        {nil, rng}

      table ->
        {case, rng} = draw(cases, rng)
        {n, rng} = :rand.uniform_s(1_000_000, rng)

        rule = %Model.DecisionRule{
          id: "ind-" <> Integer.to_string(n),
          input_entries: input_literals(table, case),
          output_entries: output_literals(table, case)
        }

        model =
          case DecisionTable.add_rule(parent, decision_id(parent, decision), rule, position: 0) do
            {:ok, model} -> model
            _ -> parent
          end

        {model, rng}
    end
  end

  defp apply_edit(parent, :output_swap, _cases, allowed, decision, rng) do
    {rule, rng} = draw_rule(parent, decision, rng)

    case rule do
      nil ->
        {nil, rng}

      rule ->
        candidates = output_candidates(rule, allowed[:output] || [])
        {edit, rng} = draw(candidates, rng)

        case edit do
          {index, old, new} ->
            entries = replace_at(rule.output_entries, index, old, new)
            {edit_rule(parent, decision, %{rule | output_entries: entries}), rng}

          nil ->
            {nil, rng}
        end
    end
  end

  defp apply_edit(parent, :input_swap, _cases, allowed, decision, rng) do
    {rule, rng} = draw_rule(parent, decision, rng)

    case rule do
      nil ->
        {nil, rng}

      rule ->
        candidates = input_candidates(rule.input_entries, allowed[:by_input] || %{})
        {edit, rng} = draw(candidates, rng)

        case edit do
          {index, old, new} ->
            entries = replace_at(rule.input_entries, index, old, new)
            {edit_rule(parent, decision, %{rule | input_entries: entries}), rng}

          nil ->
            {nil, rng}
        end
    end
  end

  defp apply_edit(parent, :rule_drop, cases, _allowed, decision, rng) do
    # Feasibility gate: only a rule the corpus SPEAKS ABOUT may be dropped.
    # A rule no recorded case matches is unobservable in the optimise
    # split — dropping it lowers complexity for free while silently
    # changing answers the evidence never exercises (a refusal the held-out
    # side depends on, say). Matched ids come from the engine's own trace.
    matched = matched_rule_ids(parent, cases, decision)
    droppable = Enum.filter(rules(parent, decision), &(&1.id in matched))
    {rule, rng} = draw(droppable, rng)
    last? = rule != nil and Space.rule_count(parent, decision) == 1

    case {rule, last?} do
      {nil, _} ->
        {nil, rng}

      {_, true} ->
        {nil, rng}

      {rule, false} ->
        model =
          case DecisionTable.remove_rule(parent, decision_id(parent, decision), rule.id) do
            {:ok, model} -> model
            _ -> parent
          end

        {model, rng}
    end
  end

  defp matched_rule_ids(parent, cases, decision) do
    cases
    |> MapSet.new(fn case ->
      case DMN.evaluate_with_trace(parent, decision, case.inputs) do
        {:ok, _value, %{matched_rules: ids}} -> ids
        _ -> []
      end
    end)
    |> MapSet.new()
    |> MapSet.to_list()
  end

  defp rules(parent, decision) do
    case Space.table(parent, decision) do
      nil -> []
      table -> table.rules
    end
  end

  # The recorded case becomes equalities on exactly its own inputs and the
  # answer it recorded — never a range the evidence does not justify.

  defp input_literals(table, %{inputs: inputs}) do
    Enum.map(table.inputs, fn clause ->
      literal_for(clause, inputs[clause.expression])
    end)
  end

  # The literal speaks the clause's type. A recorded numeric input arrives
  # as its string spelling (the engine's context carries numbers as
  # strings); a number-typed clause's equality is the unquoted literal —
  # a quoted string never matches a number, and the counterexample move
  # would be dead on every numeric table.
  defp literal_for(%{type_ref: type_ref}, value)
       when type_ref in ["number", "integer"] and is_binary(value) do
    case Integer.parse(value) do
      {int, ""} -> Integer.to_string(int)
      _ -> literal(value)
    end
  end

  defp literal_for(_clause, value), do: literal(value)

  defp output_literals(table, %{expected: expected}) do
    values =
      case expected do
        %{} = map when map_size(map) > 1 -> Enum.map(table.outputs, &map[&1.name])
        single -> [single]
      end

    Enum.map(values, &literal/1)
  end

  defp literal(value) when is_binary(value), do: "\"" <> value <> "\""
  defp literal(%Decimal{} = value), do: Decimal.to_string(value)
  defp literal(value) when is_integer(value), do: Integer.to_string(value)
  defp literal(nil), do: "-"
  defp literal(true), do: "true"
  defp literal(false), do: "false"

  defp literal(value), do: to_string(value)

  defp output_candidates(rule, allowed) do
    for {entry, index} <- Enum.with_index(rule.output_entries),
        value <- allowed,
        old = "\"" <> value <> "\"",
        String.contains?(entry, old),
        new_value <- allowed,
        new_value != value do
      {index, old, "\"" <> new_value <> "\""}
    end
  end

  defp input_candidates(entries, allowed_by_input) do
    for {entry, index} <- Enum.with_index(entries),
        {value, alternatives} <- allowed_by_input,
        old = "\"" <> value <> "\"",
        String.contains?(entry, old),
        new_value <- alternatives,
        new_value != value do
      {index, old, "\"" <> new_value <> "\""}
    end
  end

  defp replace_at(entries, index, old, new) do
    List.update_at(entries, index, fn entry -> String.replace(entry, old, new, global: false) end)
  end

  defp edit_rule(parent, decision, new_rule) do
    case DecisionTable.update_rule(parent, decision_id(parent, decision), new_rule) do
      {:ok, model} -> model
      _ -> parent
    end
  end

  defp decision_id(parent, decision) do
    Enum.find_value(parent.decisions, fn
      {id, %{name: ^decision}} -> id
      _ -> nil
    end)
  end

  defp draw_rule(parent, decision, rng) do
    case Space.table(parent, decision) do
      %{rules: []} ->
        {nil, rng}

      %{rules: rules} ->
        {index, rng} = draw_index(rules, rng)
        {Enum.at(rules, index), rng}

      nil ->
        {nil, rng}
    end
  end

  defp draw_index(list, rng) do
    {i, rng} = :rand.uniform_s(length(list), rng)
    {i - 1, rng}
  end

  defp draw([], rng), do: {nil, rng}

  defp draw(list, rng) when is_list(list) do
    {index, rng} = draw_index(list, rng)
    {Enum.at(list, index), rng}
  end
end
