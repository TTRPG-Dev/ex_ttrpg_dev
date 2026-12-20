defmodule ExTTRPGDev.CLI.Server.Handlers.Table do
  @moduledoc """
  Handles the table-play commands (#359): `characters.resources`, which
  lists a character's resources and resource actions (see
  `ExTTRPGDev.CLI.ResourcesSheet`).
  """

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.CLI.ResourcesSheet
  alias ExTTRPGDev.RuleSystems

  def handle(%{"command" => "characters.resources", "character" => slug}, state) do
    character = Characters.load_character!(slug)
    system = RuleSystems.load_system_for!(character)

    {:ok,
     %{
       resources: ResourcesSheet.resources(system, character),
       actions: ResourcesSheet.actions(system, character)
     }, state}
  end

  def handle(%{"command" => cmd}, _state),
    do: {:error, "invalid arguments for command: #{inspect(cmd)}"}
end
