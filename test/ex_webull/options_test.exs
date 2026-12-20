defmodule ExWebull.OptionsTest do
  use ExUnit.Case, async: true

  alias ExWebull.Options

  test "option_strategies/0 matches the documented API list" do
    assert Options.option_strategies() == [
             "SINGLE",
             "COVERED_STOCK",
             "STRADDLE",
             "STRANGLE",
             "VERTICAL",
             "CALENDAR",
             "BUTTERFLY",
             "CONDOR",
             "COLLAR_WITH_STOCK",
             "IRON_BUTTERFLY",
             "IRON_CONDOR",
             "DIAGONAL"
           ]

    assert Options.strategies() == Options.option_strategies()
  end

  test "strategy?/1 accepts only the documented values" do
    for strategy <- Options.option_strategies() do
      assert Options.strategy?(strategy)
    end

    refute Options.strategy?("HEDGE")
    refute Options.strategy?("single")
    refute Options.strategy?(nil)
  end

  test "parse_symbol/1 parses a call symbol" do
    assert {:ok, contract} = Options.parse_symbol("AAPL260619C00180000")

    assert contract.root == "AAPL"
    assert contract.expiry == ~D[2026-06-19]
    assert contract.option_type == "CALL"
    assert contract.strike == Decimal.new("180.00")
  end

  test "parse_symbol/1 parses a put symbol" do
    assert {:ok, contract} = Options.parse_symbol("MSFT261218P00420000")

    assert contract.root == "MSFT"
    assert contract.expiry == ~D[2026-12-18]
    assert contract.option_type == "PUT"
    assert contract.strike == Decimal.new("420.00")
  end

  test "parse_symbol/1 parses sub-dollar strikes" do
    assert {:ok, contract} = Options.parse_symbol("PINS260717C00000500")
    assert contract.strike == Decimal.new("0.50")

    assert {:ok, contract} = Options.parse_symbol("SNAP270115P00000100")
    assert contract.strike == Decimal.new("0.10")
  end

  test "parse_symbol/1 handles sub-cent strikes exactly" do
    assert {:ok, contract} = Options.parse_symbol("TEST260620C00012345")
    assert contract.strike == Decimal.new("12.345")
  end

  test "parse_symbol/1 handles multi-character roots" do
    assert {:ok, contract} = Options.parse_symbol("TSLA260619C00800000")
    assert contract.root == "TSLA"

    assert {:ok, contract} = Options.parse_symbol("SPXP260619C06900000")
    assert contract.root == "SPXP"

    assert {:ok, contract} = Options.parse_symbol("BRK.B260116P00430000")
    assert contract.root == "BRK.B"
    assert contract.strike == Decimal.new("430.00")
  end

  test "parse_symbol/1 trims legacy space padding from the root" do
    assert {:ok, contract} = Options.parse_symbol("AAPL   260619C00180000")
    assert contract.root == "AAPL"
    assert contract.expiry == ~D[2026-06-19]
  end

  test "parse_symbol/1 accepts a non-UTF-8 root unchanged" do
    assert {:ok, contract} = Options.parse_symbol(<<0xFF, "260619C00180000">>)
    assert contract.root == <<0xFF>>
  end

  test "parse_symbol/1 rejects symbols with no root" do
    assert {:error, {:invalid_length, ""}} = Options.parse_symbol("")
    assert {:error, {:invalid_length, "AAPL"}} = Options.parse_symbol("AAPL")

    # 15 bytes is expiry + option type + strike, with nothing left for
    # the root.
    assert {:error, {:invalid_length, "260619C00180000"}} =
             Options.parse_symbol("260619C00180000")

    # A root that is only padding trims to nothing.
    assert {:error, {:invalid_length, "      260619C00180000"}} =
             Options.parse_symbol("      260619C00180000")
  end

  test "parse_symbol/1 rejects unknown option-type characters" do
    assert {:error, {:invalid_option_type, "X"}} = Options.parse_symbol("AAPL260619X00180000")
    assert {:error, {:invalid_option_type, "c"}} = Options.parse_symbol("AAPL260619c00180000")
  end

  test "parse_symbol/1 rejects unparsable expirations" do
    # Month 13.
    assert {:error, {:invalid_date, "261340"}} = Options.parse_symbol("AAPL261340C00180000")

    # Day 32.
    assert {:error, {:invalid_date, "260632"}} = Options.parse_symbol("AAPL260632C00180000")

    # Non-digit characters.
    assert {:error, {:invalid_date, "2O0619"}} = Options.parse_symbol("AAPL2O0619C00180000")
  end

  test "parse_symbol/1 rejects malformed strikes" do
    assert {:error, {:invalid_strike, "0018A000"}} = Options.parse_symbol("AAPL260619C0018A000")
  end

  test "parse_symbol/1 tags non-string input" do
    assert {:error, {:invalid_symbol, 42}} = Options.parse_symbol(42)
    assert {:error, {:invalid_symbol, nil}} = Options.parse_symbol(nil)
  end

  test "parse_symbol/1 never raises on garbage input" do
    for symbol <- ["x", "!!260699C00180000", "AAAAAAAAAAAAAAAA", "AAPL260619C0018000000"] do
      result = Options.parse_symbol(symbol)

      assert match?({:ok, _}, result) or match?({:error, _}, result)
    end
  end
end
