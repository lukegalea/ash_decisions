# SPDX-FileCopyrightText: 2026 Luke Galea
#
# SPDX-License-Identifier: MIT

defmodule AshDecisions.SerialFilesGuardTest do
  # The checks are ScopedEnv.Guard.Case's (plain file reads, no database). Every list only
  # shrinks: make a file async, or move its write to ScopedEnv.Test, then delete its line.
  use ScopedEnv.Guard.Case,
    # Serial test files when the guard went in.
    serial_seed: ~w(
      test/ash_decisions/band_table_test.exs
      test/ash_decisions/base_resource_test.exs
      test/ash_decisions/catalogue_test.exs
      test/ash_decisions/diff_test.exs
      test/ash_decisions/engine_test.exs
      test/ash_decisions/evaluator_test.exs
      test/ash_decisions/feel_test.exs
      test/ash_decisions/l10n_test.exs
      test/ash_decisions/lock_order_test.exs
      test/ash_decisions/policies_test.exs
      test/ash_decisions/publish_verifiers_test.exs
      test/ash_decisions/replay_test.exs
      test/ash_decisions/resources_test.exs
      test/ash_decisions/tenancy_test.exs
      test/ash_decisions/trial_test.exs
      test/ash_decisions/try_live_test.exs
      test/ash_decisions/verification_resource_test.exs
      test/ash_decisions/web_test.exs
    )
end
