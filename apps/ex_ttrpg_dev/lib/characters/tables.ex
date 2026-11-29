defmodule ExTTRPGDev.Characters.Tables do
  @moduledoc """
  Random tables at the table: rolling on a table, listing its entries, and
  answering a character's table choices.

  Callers should use the delegating functions on `ExTTRPGDev.Characters`
  (e.g. `ExTTRPGDev.Characters.roll_table/2`); this module hosts the
  implementation.
  """

  alias ExTTRPGDev.RuleSystem.{Dice, TableRules, Vocabulary}
  alias ExTTRPGDev.RuleSystems.LoadedSystem

  @table_type Vocabulary.table_type()

  @doc """
  Rolls on a table.

  See `ExTTRPGDev.Characters.roll_table/2` for documentation.
  """
  def roll_table(%LoadedSystem{} = system, table_id) do
    with {:ok, meta} <- fetch_table(system, table_id) do
      %{total: roll} = Dice.roll(TableRules.dice(meta))
      {:ok, %{roll: roll, entry: TableRules.entry_for_roll(meta, roll)}}
    end
  end

  @doc """
  Lists a table's rows.

  See `ExTTRPGDev.Characters.table_rows/2` for documentation.
  """
  def table_rows(%LoadedSystem{} = system, table_id) do
    with {:ok, meta} <- fetch_table(system, table_id) do
      {:ok, TableRules.rows(meta)}
    end
  end

  defp fetch_table(system, table_id) do
    case Map.fetch(system.concept_metadata, {@table_type, table_id}) do
      {:ok, meta} -> {:ok, meta}
      :error -> {:error, {:unknown_table, table_id}}
    end
  end
end
