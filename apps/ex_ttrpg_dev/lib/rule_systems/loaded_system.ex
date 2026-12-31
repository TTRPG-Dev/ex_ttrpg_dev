defmodule ExTTRPGDev.RuleSystems.LoadedSystem do
  @moduledoc """
  Represents a fully loaded and validated rule system, ready for evaluation.

  Produced by `ExTTRPGDev.RuleSystems.load_system!/1`.
  """
  @type t :: %__MODULE__{}

  defstruct [
    :module,
    :graph,
    :nodes,
    :rolling_methods,
    :concept_metadata,
    :effects,
    :inventory_rules
  ]

  alias ExTTRPGDev.RuleSystem.RuleModule

  @doc """
  Each of the system's concept types' `level_field`, by type ID (see
  `ExTTRPGDev.RuleSystem.RuleModule.level_fields/1`); none for a system
  built without a module.
  """
  @spec level_fields(t()) :: %{String.t() => String.t()}
  def level_fields(%__MODULE__{module: %RuleModule{} = module}),
    do: RuleModule.level_fields(module)

  def level_fields(%__MODULE__{}), do: %{}
end
