# SPDX-FileCopyrightText: 2026 Luke Galea
#
# SPDX-License-Identifier: MIT

defmodule AshDecisions.LockOrder do
  @moduledoc """
  The host's own lock first, a definition's row after it.

  A host may take a lock of its own with every write to a definition. An audit log written in
  order does: the tenant's lock is taken, the event is written, and then the row. Discarding a
  draft reads it `FOR UPDATE` before it is deleted, so on such a host a discard would hold the
  row and want the host's lock, while a publish of the same draft held the host's lock and
  wanted the row. Postgres ends one of the two (`40P01`).

  A host with such a lock names the function that takes it:

      config :ash_decisions, host_lock: {MyApp.Audit, :lock!, []}

  It is called as `MyApp.Audit.lock!(tenant)`, with any configured arguments after the
  tenant, inside the transaction and before the row is locked. It must take the **same lock
  the host's writes take**, hold it until the transaction ends (`pg_advisory_xact_lock`, not a
  session lock), and allow being taken again by a transaction that already holds it. `tenant`
  is `nil` for a definition of no tenant.

  `ash_bpmn` has the same setting under its own application name, so a host that uses both
  gives both the same function. Nothing is configured by default, and then no lock is added.
  """

  alias AshDecisions.Config

  @doc "Takes the host's lock for `tenant` in the current transaction, if the host has one."
  @spec host_lock!(term()) :: :ok
  def host_lock!(tenant) do
    case Config.host_lock() do
      nil ->
        :ok

      {module, function, args} ->
        apply(module, function, [tenant | args])
        :ok
    end
  end
end
