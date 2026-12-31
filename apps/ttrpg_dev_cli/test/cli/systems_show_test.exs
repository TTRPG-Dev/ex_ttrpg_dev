defmodule ExTTRPGDev.CLI.SystemsShowTest do
  use ExUnit.Case, async: true

  alias ExTTRPGDev.CLI.Server

  @initial_state %{pending: %{}, next_id: 1}

  defp show(args) do
    cmd = Map.merge(%{"command" => "systems.show", "system" => "dnd_5e_srd"}, args)
    elem(Server.handle_command(cmd, @initial_state), 0)
  end

  describe "a concept type the system doesn't declare" do
    test "is refused, with or without a concept" do
      for args <- [
            %{"concept_type" => "potion"},
            %{"concept_type" => "potion", "concept_id" => "healing"}
          ] do
        assert %{status: "error", message: message} = show(args)
        assert message == ~s|rule system "dnd_5e_srd" has no concept type "potion"|
      end
    end

    test "is refused when it isn't a string" do
      assert %{status: "error", message: message} = show(%{"concept_type" => 3})
      assert message == ~s|rule system "dnd_5e_srd" has no concept type 3|
    end
  end
end
