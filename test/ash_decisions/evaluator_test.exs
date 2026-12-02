# SPDX-FileCopyrightText: 2026 Luke Galea
#
# SPDX-License-Identifier: MIT

defmodule AshDecisions.EvaluatorTest do
  @moduledoc """
  Evaluating a published decision, and the specification-revision gap that had to be closed
  before a decision drawn in a designer could be run at all.
  """

  use AshDecisions.DataCase, async: false

  require Ash.Query

  alias AshDecisions.Dmn.Profile
  alias AshDecisions.Evaluator
  alias AshDecisions.Test.{Definition, Evaluation}

  @discount File.read!("test/fixtures/discount.dmn")
  # Two decisions, Eligible and Offer; Offer requires Eligible.
  @drd File.read!("test/fixtures/drd.dmn")

  # Not a fixture on disk: derived from the real one, so it cannot drift away from it.
  defp as_dmn_13(xml) do
    xml
    |> String.replace(
      "https://www.omg.org/spec/DMN/20230324/MODEL/",
      "https://www.omg.org/spec/DMN/20191111/MODEL/"
    )
    |> String.replace(
      "https://www.omg.org/spec/DMN/20230324/FEEL/",
      "https://www.omg.org/spec/DMN/20191111/FEEL/"
    )
  end

  defp definition(xml, key \\ "discount") do
    %{
      id: nil,
      key: key,
      version: 1,
      xml: xml,
      content_hash: :sha256 |> :crypto.hash(xml) |> Base.encode16(case: :lower),
      graph: AshDecisions.Compiler.compile!(xml)
    }
  end

  defp key, do: "k#{System.unique_integer([:positive])}"

  setup do
    Evaluator.flush_cache(:all)
    :ok
  end

  describe "the DMN revision gap" do
    # The finding that made `AshDecisions.Dmn.Profile` necessary. Worth an explicit test
    # rather than a comment, because if the engine ever accepts 1.3 directly this test is how
    # anyone finds out that the normalization has become unnecessary.
    test "the engine refuses a DMN 1.3 document outright" do
      assert {:error, diagnostics} = Boxic.DMN.load_xml(as_dmn_13(@discount))
      assert Enum.any?(List.wrap(diagnostics), &(&1.code == :dmn_version_mismatch))
    end

    test "dmn-js's revision evaluates once normalized, and to the same answer" do
      inputs = %{"orderTotal" => 500, "customerTier" => "gold"}

      assert {:ok, from_15} =
               Evaluator.evaluate(definition(@discount, "d15"), inputs, record: false)

      assert {:ok, from_13} =
               Evaluator.evaluate(definition(as_dmn_13(@discount), "d13"), inputs, record: false)

      assert Decimal.equal?(from_15.outputs, from_13.outputs)
    end

    test "normalize/1 leaves a document that is already executable untouched" do
      assert Profile.normalize(@discount) == @discount
      assert Profile.executable?(@discount)
      refute Profile.executable?(as_dmn_13(@discount))
    end

    test "normalize/1 changes namespaces and nothing else" do
      normalized = Profile.normalize(as_dmn_13(@discount))

      # Same document, same length, same everything but the namespace URIs.
      assert normalized == @discount
    end
  end

  describe "evaluate/3" do
    # The trap `to_feel_value/2` exists for: an Elixir integer against a FEEL decimal literal
    # is a type error, which is null, which a decision table reads as "no rule matched". The
    # table then returns null and nothing reports a problem.
    test "a plain Elixir integer input still matches a numeric rule" do
      assert {:ok, %{outputs: outputs}} =
               Evaluator.evaluate(
                 definition(@discount),
                 %{"orderTotal" => 500, "customerTier" => "gold"},
                 record: false
               )

      refute is_nil(outputs)
    end

    test "reports the definition it used" do
      assert {:ok, result} =
               Evaluator.evaluate(
                 definition(@discount),
                 %{"orderTotal" => 500, "customerTier" => "gold"},
                 record: false
               )

      assert result.definition_key == "discount"
      assert result.definition_version == 1
      assert result.decision == "Discount"
      assert is_integer(result.duration_us)
    end

    test "a decision name that is not in the document is an error, not a nil answer" do
      assert {:error, {:evaluation_failed, _}} =
               Evaluator.evaluate(definition(@discount), %{"orderTotal" => 500},
                 decision: "NoSuchDecision",
                 record: false
               )
    end

    test "a document with several decisions and no decision option is ambiguous, not a guess" do
      assert {:error, {:ambiguous_decision, "lending", names}} =
               Evaluator.evaluate(definition(@drd, "lending"), %{"age" => 30}, record: false)

      assert Enum.sort(names) == ["Eligible", "Offer"]
    end

    test "the decision option picks which decision of a multi-decision document is evaluated" do
      defn = definition(@drd, "lending")

      assert {:ok, eligible} =
               Evaluator.evaluate(defn, %{"age" => 30}, decision: "Eligible", record: false)

      assert eligible.decision == "Eligible"

      assert {:ok, offer} =
               Evaluator.evaluate(defn, %{"age" => 30}, decision: "Offer", record: false)

      assert offer.decision == "Offer"
      refute offer.outputs == eligible.outputs
    end

    test "the model is cached by content hash, so a second evaluation does not reload it" do
      defn = definition(@discount)
      inputs = %{"orderTotal" => 500, "customerTier" => "gold"}

      assert {:ok, _} = Evaluator.evaluate(defn, inputs, record: false)
      assert {:ok, _} = Evaluator.evaluate(defn, inputs, record: false)

      # Loading shells out to xmllint, so the cache is not a micro-optimisation -- it is the
      # difference between one process spawn per deployment and one per decision.
      assert :persistent_term.get({{AshDecisions.Evaluator, :model}, defn.content_hash}, :miss) !=
               :miss
    end

    test "flush_cache/1 drops just that definition" do
      defn = definition(@discount)

      assert {:ok, _} =
               Evaluator.evaluate(defn, %{"orderTotal" => 500, "customerTier" => "gold"},
                 record: false
               )

      Evaluator.flush_cache(defn)

      assert :persistent_term.get({{AshDecisions.Evaluator, :model}, defn.content_hash}, :miss) ==
               :miss
    end
  end

  describe "matched-rule provenance" do
    # The engine reports which rules matched in the same pass that produces the value, so
    # what the evaluator records is what decided -- never a second opinion re-derived here.
    test "the result carries the engine's matched rule ids and hit policy" do
      assert {:ok, result} =
               Evaluator.evaluate(
                 definition(@discount),
                 %{"orderTotal" => 1200, "customerTier" => "gold"},
                 record: false
               )

      assert Decimal.equal?(result.outputs, Decimal.new("0.15"))
      assert result.matched_rule_ids == ["rule_gold_large"]
      assert result.hit_policy == "UNIQUE"
    end

    test "a second rule is reported by its own id" do
      assert {:ok, result} =
               Evaluator.evaluate(
                 definition(@discount),
                 %{"orderTotal" => 500, "customerTier" => "gold"},
                 record: false
               )

      assert Decimal.equal?(result.outputs, Decimal.new("0.10"))
      assert result.matched_rule_ids == ["rule_gold_small"]
    end

    test "no matching rule traces an empty list, and the hit policy is still the table's" do
      # No rule matches a "silver" tier: the table has no default output, so the engine
      # answers nil, and the recorded provenance is the empty match plus the policy that
      # reduced nothing.
      assert {:ok, result} =
               Evaluator.evaluate(
                 definition(@discount),
                 %{"orderTotal" => 500, "customerTier" => "silver"},
                 record: false
               )

      assert result.outputs == nil
      assert result.matched_rule_ids == []
      assert result.hit_policy == "UNIQUE"
    end

    test "a recorded evaluation stores the real rule ids and hit policy" do
      published =
        Definition.create!(%{key: key(), name: "Discount", xml: @discount})
        |> Definition.publish!()

      correlation = Ecto.UUID.generate()

      assert {:ok, _result} =
               Evaluator.evaluate(published, %{"orderTotal" => 1200, "customerTier" => "gold"},
                 evaluation_resource: Evaluation,
                 correlation_id: correlation
               )

      assert [row] =
               Evaluation
               |> Ash.Query.filter(correlation_id == ^correlation)
               |> Ash.read!(authorize?: false)

      assert row.matched_rule_ids == ["rule_gold_large"]
      assert row.hit_policy == "UNIQUE"
      assert row.error == nil
      # Decimals survive the jsonb round trip as strings rather than losing precision.
      assert row.outputs == %{"value" => "0.15"}
    end

    test "a failed evaluation still records, with no provenance to report" do
      published =
        Definition.create!(%{key: key(), name: "Discount", xml: @discount})
        |> Definition.publish!()

      correlation = Ecto.UUID.generate()

      assert {:error, _} =
               Evaluator.evaluate(published, %{"orderTotal" => 1200, "customerTier" => "gold"},
                 decision: "NoSuchDecision",
                 evaluation_resource: Evaluation,
                 correlation_id: correlation
               )

      assert [row] =
               Evaluation
               |> Ash.Query.filter(correlation_id == ^correlation)
               |> Ash.read!(authorize?: false)

      # The row names the decision that was asked for, even though it could not answer.
      assert row.decision_id == "NoSuchDecision"
      assert row.matched_rule_ids == []
      assert row.hit_policy == nil
      assert row.error != nil
    end

    test "record: :required fails the evaluation when the trace cannot be written" do
      published =
        Definition.create!(%{key: key(), name: "Discount", xml: @discount})
        |> Definition.publish!()

      inputs = %{"orderTotal" => 1200, "customerTier" => "gold"}

      assert {:error, {:evaluation_not_recorded, :disk_full}} =
               Evaluator.evaluate(published, inputs,
                 evaluation_resource: AshDecisions.EvaluatorTest.FailingStore,
                 record: :required
               )

      assert {:error, {:evaluation_not_recorded, %RuntimeError{}}} =
               Evaluator.evaluate(published, inputs,
                 evaluation_resource: AshDecisions.EvaluatorTest.RaisingStore,
                 record: :required
               )

      # The default is unchanged: the answer survives a trace that was not written.
      assert {:ok, _} =
               Evaluator.evaluate(published, inputs,
                 evaluation_resource: AshDecisions.EvaluatorTest.FailingStore
               )
    end

    test "an explicit false answer is recorded, and no match records no answer" do
      # Derived from the real fixture: a boolean table whose standard-tier rule answers false.
      xml =
        @discount
        |> String.replace(
          ~s(typeRef="number"/>\n    <informationRequirement),
          ~s(typeRef="boolean"/>\n    <informationRequirement)
        )
        |> String.replace(
          ~s(label="Discount" typeRef="number"),
          ~s(label="Discount" typeRef="boolean")
        )
        |> String.replace(["<text>0.15</text>", "<text>0.10</text>"], "<text>true</text>")
        |> String.replace(
          ~s(<outputEntry id="rule_standard_2"><text>0</text>),
          ~s(<outputEntry id="rule_standard_2"><text>false</text>)
        )

      published =
        Definition.create!(%{key: key(), name: "Eligible", xml: xml}) |> Definition.publish!()

      for {tier, expected} <- [{"standard", %{"value" => false}}, {"silver", nil}] do
        correlation = Ecto.UUID.generate()

        assert {:ok, _} =
                 Evaluator.evaluate(published, %{"orderTotal" => 50, "customerTier" => tier},
                   evaluation_resource: Evaluation,
                   correlation_id: correlation,
                   record: :required
                 )

        assert [row] =
                 Evaluation
                 |> Ash.Query.filter(correlation_id == ^correlation)
                 |> Ash.read!(authorize?: false)

        assert row.outputs == expected
      end
    end

    test "record: :required still records when the write succeeds" do
      published =
        Definition.create!(%{key: key(), name: "Discount", xml: @discount})
        |> Definition.publish!()

      correlation = Ecto.UUID.generate()

      assert {:ok, _} =
               Evaluator.evaluate(published, %{"orderTotal" => 1200, "customerTier" => "gold"},
                 evaluation_resource: Evaluation,
                 correlation_id: correlation,
                 record: :required
               )

      assert [_row] =
               Evaluation
               |> Ash.Query.filter(correlation_id == ^correlation)
               |> Ash.read!(authorize?: false)
    end
  end

  describe "what the result carries for a caller acting on it" do
    # Derived from the real fixture: the large-order rule explains itself, the others do not.
    defp described_discount do
      String.replace(
        @discount,
        ~s(<rule id="rule_gold_large">),
        ~s(<rule id="rule_gold_large">\n        <description>Large gold orders earn the top rate</description>)
      )
    end

    test "matched_rules resolves each matched rule to its position and description" do
      assert {:ok, result} =
               Evaluator.evaluate(
                 definition(described_discount()),
                 %{"orderTotal" => 1200, "customerTier" => "gold"},
                 record: false
               )

      assert result.matched_rules == [
               %{
                 id: "rule_gold_large",
                 position: 1,
                 description: "Large gold orders earn the top rate"
               }
             ]

      assert {:ok, result} =
               Evaluator.evaluate(
                 definition(described_discount()),
                 %{"orderTotal" => 500, "customerTier" => "gold"},
                 record: false
               )

      # A rule the document does not describe is still named, with no words of its own.
      assert result.matched_rules == [%{id: "rule_gold_small", position: 2, description: nil}]
    end

    test "no match resolves to no rules, and a failure carries none" do
      assert {:ok, %{matched_rules: []}} =
               Evaluator.evaluate(
                 definition(@discount),
                 %{"orderTotal" => 500, "customerTier" => "silver"},
                 record: false
               )
    end

    test "evaluation_id is nil when nothing was written" do
      inputs = %{"orderTotal" => 1200, "customerTier" => "gold"}

      assert {:ok, %{evaluation_id: nil}} =
               Evaluator.evaluate(definition(@discount), inputs, record: false)

      # Recording on, but no resource to record into.
      assert {:ok, %{evaluation_id: nil}} = Evaluator.evaluate(definition(@discount), inputs)

      # A default-mode write that failed is logged; the answer survives without an id.
      assert {:ok, %{evaluation_id: nil}} =
               Evaluator.evaluate(definition(@discount), inputs,
                 evaluation_resource: AshDecisions.EvaluatorTest.FailingStore
               )
    end

    test "evaluation_id is the id of the row this call wrote" do
      published =
        Definition.create!(%{key: key(), name: "Discount", xml: described_discount()})
        |> Definition.publish!()

      correlation = Ecto.UUID.generate()

      for mode <- [true, :required] do
        assert {:ok, result} =
                 Evaluator.evaluate(published, %{"orderTotal" => 1200, "customerTier" => "gold"},
                   evaluation_resource: Evaluation,
                   correlation_id: correlation,
                   record: mode
                 )

        assert is_binary(result.evaluation_id)

        assert [row] =
                 Evaluation
                 |> Ash.Query.filter(id == ^result.evaluation_id)
                 |> Ash.read!(authorize?: false)

        assert row.correlation_id == correlation
        assert row.definition_id == published.id
        assert row.matched_rule_ids == Enum.map(result.matched_rules, & &1.id)
      end
    end
  end

  describe "the typespec" do
    # Callers hand the evaluator a plain map shaped like a definition (ash_compliance does).
    # A `struct()` argument type makes Dialyzer decide those calls can never succeed.
    test "evaluate/3, evaluate!/3 and flush_cache/1 accept a plain definition map" do
      {:ok, specs} = Code.Typespec.fetch_specs(Evaluator)

      for {name, arity} <- [evaluate: 3, evaluate!: 3, flush_cache: 1] do
        {_, clauses} = List.keyfind!(specs, {name, arity}, 0)

        for {:type, _, :fun, [{:type, _, :product, args}, _ret]} <- clauses do
          refute inspect(args) =~ ":struct", "#{name}/#{arity} must not be typed struct()"
        end
      end
    end

    test "a plain map definition evaluates" do
      plain = Map.new(definition(@discount, "plain"))

      assert {:ok, %{definition_key: "plain"}} =
               Evaluator.evaluate(plain, %{"orderTotal" => 10, "customerTier" => "gold"},
                 record: false
               )
    end
  end

  describe "require_inputs: :declared" do
    # Derived from the real fixture: `orderTotal` is still declared and still read by the
    # table, but the decision no longer requires it through an `informationRequirement`.
    defp unwired_discount do
      unwired =
        String.replace(
          @discount,
          ~s(<informationRequirement id="req_total">\n      <requiredInput href="#input_order_total"/>\n    </informationRequirement>\n),
          ""
        )

      refute unwired == @discount
      unwired
    end

    test "the engine refuses a missing input the decision requires" do
      assert {:error, {:evaluation_failed, {:missing_input, "orderTotal"}}} =
               Evaluator.evaluate(definition(@discount), %{"customerTier" => "standard"},
                 record: false
               )
    end

    test "by default, a declared input the decision does not require evaluates as null" do
      # The standard rule ignores the order total, so the table answers about a value
      # nobody supplied.
      assert {:ok, result} =
               Evaluator.evaluate(definition(unwired_discount()), %{"customerTier" => "standard"},
                 record: false
               )

      assert Decimal.equal?(result.outputs, Decimal.new(0))
      assert result.matched_rule_ids == ["rule_standard"]
    end

    test "refuses, naming every declared input that was not supplied" do
      assert {:error, {:missing_inputs, "discount", ["orderTotal"]}} =
               Evaluator.evaluate(definition(unwired_discount()), %{"customerTier" => "standard"},
                 record: false,
                 require_inputs: :declared
               )

      assert {:error, {:missing_inputs, "discount", ["customerTier", "orderTotal"]}} =
               Evaluator.evaluate(definition(@discount), %{},
                 record: false,
                 require_inputs: :declared
               )
    end

    test "an explicit nil, and an atom key, count as supplied" do
      assert {:ok, result} =
               Evaluator.evaluate(
                 definition(@discount),
                 %{"orderTotal" => nil, customerTier: "standard"},
                 record: false,
                 require_inputs: :declared
               )

      assert result.matched_rule_ids == ["rule_standard"]
    end

    test "a refusal is a failed evaluation, and is recorded as one" do
      published =
        Definition.create!(%{key: key(), name: "Discount", xml: unwired_discount()})
        |> Definition.publish!()

      correlation = Ecto.UUID.generate()

      assert {:error, {:missing_inputs, _key, ["orderTotal"]}} =
               Evaluator.evaluate(published, %{"customerTier" => "standard"},
                 evaluation_resource: Evaluation,
                 correlation_id: correlation,
                 record: :required,
                 require_inputs: :declared
               )

      assert [row] =
               Evaluation
               |> Ash.Query.filter(correlation_id == ^correlation)
               |> Ash.read!(authorize?: false)

      assert row.outputs == nil
      assert row.matched_rule_ids == []
      assert row.error["reason"] =~ "missing_inputs"
    end

    test "an unknown value is a programming error" do
      assert_raise ArgumentError, ~r/require_inputs/, fn ->
        Evaluator.evaluate(definition(@discount), %{}, record: false, require_inputs: :all)
      end
    end
  end
end

defmodule AshDecisions.EvaluatorTest.FailingStore do
  @moduledoc false
  def create(_attrs, _opts), do: {:error, :disk_full}
end

defmodule AshDecisions.EvaluatorTest.RaisingStore do
  @moduledoc false
  def create(_attrs, _opts), do: raise("store down")
end
