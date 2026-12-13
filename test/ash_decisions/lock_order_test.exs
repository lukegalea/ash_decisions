# SPDX-FileCopyrightText: 2026 Luke Galea
#
# SPDX-License-Identifier: MIT

defmodule AshDecisions.LockOrderTest do
  @moduledoc """
  The host's lock first, a definition's row after it (`AshDecisions.LockOrder`), on committed
  rows and separate connections.

  The host takes a lock of its own with every write to a definition
  (`AshDecisions.Test.Audited`), as one whose audit log is written in order does. Somebody
  publishes a draft while somebody else discards it, and both wait for that lock before either
  gets it.
  """

  use AshDecisions.CommittedCase, async: false

  alias AshDecisions.Test.{Audited, Definition}

  setup do
    xml = File.read!("test/fixtures/discount.dmn")
    %{draft: Definition.create!(%{key: "approval", name: "Approval", xml: xml})}
  end

  test "a draft published while it is being discarded stays", %{draft: draft} do
    Application.put_env(:ash_decisions, :host_lock, {Audited, :lock!, [self()]})
    Audited.on()

    results = in_turn(&Audited.lock!/0, publish_then_discard(draft))

    refute deadlock?(results), inspect(results)
    assert [{:ok, %{status: :published}}, {:error, %Ash.Error.Invalid{}}] = results
    assert Ash.get!(Definition, draft.id).status == :published
    assert_received {:host_lock, nil}
  end

  test "on a host that takes a lock and does not say so, one of the two is ended", %{draft: draft} do
    Audited.on()

    assert deadlock?(in_turn(&Audited.lock!/0, publish_then_discard(draft)))
  end

  test "the host's function is given the tenant, and then its own arguments" do
    Application.put_env(:ash_decisions, :host_lock, {Audited, :lock!, [self()]})

    assert :ok = AshDecisions.LockOrder.host_lock!("acme")
    assert_received {:host_lock, "acme"}
  end

  test "nothing is taken when nothing is configured" do
    assert :ok = AshDecisions.LockOrder.host_lock!("acme")
    refute_received {:host_lock, _}
  end

  defp publish_then_discard(draft) do
    [fn -> Definition.publish(draft) end, fn -> Definition.discard(draft) end]
  end
end
