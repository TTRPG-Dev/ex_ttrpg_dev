defmodule ZeroDiceTest do
  # Zero dice is a real input: a count computed from a formula, such as
  # half a level rounded up for a character without the class.
  use ExUnit.Case, async: true

  test "rolling zero dice rolls none, however the dice are given" do
    assert DiceLib.Basic.roll(0, 6) == []
    assert DiceLib.Basic.roll({0, 6}) == []
    assert DiceLib.Basic.roll("0d6") == []
    assert DiceLib.roll("0d6") == []
    assert DiceLib.roll({0, 6}, %{}) == []
  end

  test "options on zero dice roll none, without raising" do
    for options <- [
          %{die_mod: 2},
          %{drop_lowest: 1},
          %{reroll: 1},
          %{reroll: [1, 2]},
          %{die_mod: -1, drop_lowest: 2, reroll: 6}
        ] do
      assert DiceLib.roll("0d6", options) == []
    end
  end

  test "an impossible reroll is refused for zero dice too" do
    assert_raise ArgumentError, "cannot reroll every face of a d2: [1, 2]", fn ->
      DiceLib.roll("0d2", %{reroll: [1, 2]})
    end
  end

  test "multi_roll! rolls none for a zero-dice spec among others" do
    assert [{"0d6", []}, {"2d1", [1, 1]}] = DiceLib.Basic.multi_roll!(["0d6", "2d1"])
  end
end
