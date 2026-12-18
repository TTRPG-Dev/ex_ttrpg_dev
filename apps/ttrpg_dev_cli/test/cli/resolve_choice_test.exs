defmodule ExTTRPGDev.CLI.ResolveChoiceTest do
  # characters.resolve_choice answers through the library
  # (Characters.resolve_choice/5), so an answer that ends a grant deletes
  # the answers under it, as every other change does (#332).
  use ExUnit.Case, async: false

  alias ExTTRPGDev.Characters
  alias ExTTRPGDev.Characters.Decision
  alias ExTTRPGDev.CLI.Server
  alias ExTTRPGDev.CLI.Test.GrantsSystem
  alias ExTTRPGDev.Globals
  alias ExTTRPGDev.RuleSystems

  @focus %Decision{scope: {"feature", "battle_focus"}, choice: "skill", selection: "athletics"}

  # The grants fixture as a user-defined system in the store, with Battle
  # Focus granted while the attack bonus is under 4, and a barbarian
  # fighting style choice (Archery gives 2; Rage, at level 1, another 2).
  setup do
    dir = Path.join(Globals.local_system_configs_path(), "grants_test")
    File.rm_rf!(dir)
    File.mkdir_p!(Path.dirname(dir))
    File.cp_r!(GrantsSystem.path(), dir)

    classes = Path.join(dir, "concepts/classes.toml")

    File.write!(
      classes,
      String.replace(
        File.read!(classes),
        ~s|when = "condition('raging').applied"|,
        ~s|when = "character_trait('attack_bonus').bonus < 4"|
      ) <>
        """

        [class.barbarian.choices.style]
        type = "fighting_style"
        options = ["archery", "defense"]
        """
    )

    RuleSystems.load_system!("grants_test")

    barbarian = GrantsSystem.barbarian(1)
    barbarian = %{barbarian | decisions: barbarian.decisions ++ [@focus]}
    Characters.save_character!(barbarian, true)
    slug = barbarian.metadata.slug

    on_exit(fn ->
      Characters.delete_character(slug)
      File.rm_rf!(dir)
    end)

    %{slug: slug}
  end

  test "an answer that ends a grant deletes the answers under it", %{slug: slug} do
    {resp, _state} =
      Server.handle_command(
        %{
          "command" => "characters.resolve_choice",
          "character" => slug,
          "scope_type" => "class",
          "scope_id" => "barbarian",
          "choice" => "style",
          "selection" => "archery"
        },
        %{pending: %{}, next_id: 1}
      )

    assert resp.status == "ok"
    decisions = Characters.load_character!(slug).decisions
    assert %Decision{scope: {"class", "barbarian"}, selection: "archery"} = List.last(decisions)
    refute @focus in decisions
  end
end
