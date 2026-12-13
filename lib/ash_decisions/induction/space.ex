# SPDX-FileCopyrightText: 2026 Luke Galea
#
# SPDX-License-Identifier: MIT

defmodule AshDecisions.Induction.Space do
  @moduledoc """
  The decision-table Space (the Ash Synthesis plan's S2): search over the closed
  DMN IR itself, with `Boxic.DMN` as both the candidate shape and the
  sandbox.

  A candidate IS a `%Boxic.DMN.Model{}` — data, never code. `evaluate/3`
  delegates to `Boxic.DMN.evaluate/3`, the package's own pure interpreter,
  so every candidate is judged by the same engine that will run it in
  production (no second opinion, no re-implementation). `valid?/2` runs the
  package's serializability check plus a decision-exists check; the
  XSD-validating load and `AshDecisions`' published-definition verifier stay
  where they belong — at the artifact gate, when a winner is encoded into a
  document for a person to review (ADR 0096: the kernel proposes, the IR's
  own checker fences, the activating person is the author of record).

  The context carries the decision name: `%{decision: "band"}`. Cases are
  `%{inputs: %{...}}` maps; what the case expects lives on the case too
  (`expected:`), read by the scorer, never by this module.
  """

  @behaviour AshInduction.Space

  alias Boxic.DMN
  alias Boxic.DMN.Model

  @impl true
  def root(%{model: model}), do: model

  @impl true
  def canonical_key(model) do
    "sha256:" <> Base.encode16(:crypto.hash(:sha256, :erlang.term_to_binary(model)), case: :lower)
  end

  @impl true
  def valid?(model, %{decision: name}) when is_map(model) do
    table(model, name) != nil and DMN.validate_serializable(model) == :ok
  end

  def valid?(_model, _context), do: false

  @impl true
  def evaluate(model, %{inputs: inputs}, %{decision: name}) do
    DMN.evaluate(model, name, inputs)
  end

  def evaluate(_model, _case, _context), do: {:error, :no_inputs}

  @impl true
  def complexity(model, %{decision: name}) do
    case table(model, name) do
      nil ->
        # A candidate that lost its table cannot be repaired by a proposer
        # that only edits tables; price it out of every island.
        1.0e6

      table ->
        rules = length(table.rules)

        conditions =
          Enum.sum(Enum.map(table.rules, fn rule -> length(rule.input_entries) end))

        # Complexity must stay subdominant to error: a rule costs a tenth of
        # a wrong case, so a chain of fixing rules can outrank a collapsed
        # table, and compression still breaks ties among equal-error
        # candidates (the paper's second term, λc ≪ error).
        1.0 + rules * 0.1 + conditions * 0.01
    end
  end

  @doc """
  The decision's table, or `nil` when the model has no such decision or the
  decision's expression is not a decision table.
  """
  @spec table(Model.t(), String.t()) :: Model.DecisionTable.t() | nil
  def table(%Model{} = model, name) when is_binary(name) do
    model.decisions
    |> Map.values()
    |> Enum.find_value(fn
      %Model.Decision{name: ^name, expression: %Model.DecisionTable{} = table} -> table
      _ -> nil
    end)
  end

  @doc """
  The rule count of the decision's table — the scorer's structural distance.
  """
  @spec rule_count(Model.t(), String.t()) :: non_neg_integer()
  def rule_count(model, name) do
    case table(model, name) do
      nil -> 0
      table -> length(table.rules)
    end
  end
end
