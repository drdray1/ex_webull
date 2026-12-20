defmodule ExWebull.Options do
  @moduledoc """
  Option strategy constants and OCC contract symbol parsing.

  ## `option_strategy` values

  Option orders placed through `ExWebull.Trading` carry an
  `option_strategy` field. The Webull API accepts the values below
  ([Place Order reference](https://developer.webull.com/apis/docs/reference/common-order-place)):

  | Value | Strategy |
  |---|---|
  | `"SINGLE"` | Single-leg option order |
  | `"COVERED_STOCK"` | Buy/sell stock + sell/buy call (covered call or buy-write) |
  | `"STRADDLE"` | Buy/sell a call and put at the same strike and expiration |
  | `"STRANGLE"` | Buy/sell a call and put at different strikes, same expiration |
  | `"VERTICAL"` | Two options of the same type with different strikes |
  | `"CALENDAR"` | Two options of the same type and strike with different expirations |
  | `"BUTTERFLY"` | Three-strike strategy combining a bull and bear spread |
  | `"CONDOR"` | Four-strike strategy with two middle strikes |
  | `"COLLAR_WITH_STOCK"` | Own stock + buy put + sell call |
  | `"IRON_BUTTERFLY"` | Sell a straddle and buy strangles for protection |
  | `"IRON_CONDOR"` | Sell a strangle and buy a wider strangle for protection |
  | `"DIAGONAL"` | Two options of the same type with different strikes and expirations |

  `option_strategies/0` returns the list and `strategy?/1` checks
  membership. The `MASTER`, `STOP_PROFIT`, and `STOP_LOSS` combo types
  are only supported when `option_strategy` is `"SINGLE"`; multi-leg
  strategies only support `"NORMAL"`.

  ## OCC symbols

  `parse_symbol/1` parses an OCC contract symbol such as
  `"AAPL260619C00180000"` into its parts:

      {:ok, contract} = ExWebull.Options.parse_symbol("AAPL260619C00180000")
      contract.root         # => "AAPL"
      contract.expiry       # => ~D[2026-06-19]
      contract.option_type  # => "CALL"
      contract.strike       # => a Decimal of 180.00

  The symbol is `<root><YYMMDD><C|P><strike>`:

    - The root is one or more characters. Legacy OCC pads it with
      spaces to a fixed width; trailing padding is trimmed.
    - The expiry is a six-digit `YYMMDD` expiration date; years are
      read as `20YY`.
    - The option type is `C` (call) or `P` (put).
    - The strike is eight zero-padded digits with the decimal point
      three places from the right: `00000500` is `0.50` and
      `00180000` is `180.00`. Sub-cent strikes are kept exact.

  Malformed input returns `{:error, {:invalid_length, symbol}}`,
  `{:error, {:invalid_option_type, char}}`,
  `{:error, {:invalid_date, date}}`, or
  `{:error, {:invalid_strike, strike}}`, and never raises.
  """

  @option_strategies [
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

  @type parsed_option :: %{
          root: String.t(),
          expiry: Date.t(),
          option_type: String.t(),
          strike: Decimal.t()
        }

  @doc """
  The `option_strategy` values the Webull API accepts on option orders.

      ExWebull.Options.option_strategies()
      # => ["SINGLE", "COVERED_STOCK", "STRADDLE", ...]

  Use the list to fill in the `option_strategy` field of the orders
  passed to `ExWebull.Trading.place_order/4`.
  """
  @spec option_strategies() :: [String.t()]
  def option_strategies, do: @option_strategies

  @doc """
  Alias for `option_strategies/0`.
  """
  @spec strategies() :: [String.t()]
  def strategies, do: option_strategies()

  @doc """
  Returns `true` if `strategy` is one of the documented
  `option_strategy` values, `false` otherwise.

      ExWebull.Options.strategy?("IRON_CONDOR")
      # => true
  """
  @spec strategy?(String.t()) :: boolean()
  def strategy?(strategy), do: strategy in @option_strategies

  @doc """
  Parses an OCC option symbol into its parts.

      ExWebull.Options.parse_symbol("AAPL260619C00180000")
      # => {:ok, %{root: "AAPL", expiry: ~D[2026-06-19], option_type: "CALL", strike: Decimal.new("180.00")}}

  Returns `{:ok, contract}` where `contract` has `:root` (the underlying
  symbol), `:expiry` (a `Date.t()`), `:option_type` (`"CALL"` or
  `"PUT"`), and `:strike` (a `Decimal.t()`, e.g. `Decimal.new("180.00")`
  — see the module docs for the encoding).

  Malformed input returns a tagged error and never raises:

    - `{:error, {:invalid_length, symbol}}` — fewer than one root
      character, or a root that trims to nothing.
    - `{:error, {:invalid_option_type, char}}` — the option-type
      character is neither `C` nor `P`.
    - `{:error, {:invalid_date, date}}` — the expiry is not digits or
      is not a real `YYMMDD` date.
    - `{:error, {:invalid_strike, strike}}` — the strike field is not
      eight digits.
    - `{:error, {:invalid_symbol, input}}` — `input` is not a string.
  """
  @spec parse_symbol(String.t()) ::
          {:ok, parsed_option()}
          | {:error, {:invalid_symbol, term()}}
          | {:error, {:invalid_length, String.t()}}
          | {:error, {:invalid_option_type, String.t()}}
          | {:error, {:invalid_date, String.t()}}
          | {:error, {:invalid_strike, String.t()}}
  def parse_symbol(symbol) when is_binary(symbol) do
    with {:ok, root, expiry_part, type_part, strike_part} <- split_symbol(symbol),
         {:ok, option_type} <- fetch_option_type(type_part),
         {:ok, expiry} <- fetch_expiry(expiry_part),
         {:ok, strike} <- fetch_strike(strike_part) do
      {:ok, %{root: root, expiry: expiry, option_type: option_type, strike: strike}}
    end
  end

  def parse_symbol(other), do: {:error, {:invalid_symbol, other}}

  # Splits `root`, `YYMMDD`, option type character, and 8-digit strike.
  # Fixed-width fields come off the end, so any root length parses.
  defp split_symbol(symbol) when byte_size(symbol) < 16 do
    {:error, {:invalid_length, symbol}}
  end

  defp split_symbol(symbol) do
    root_size = byte_size(symbol) - 15

    <<root::binary-size(^root_size), expiry::binary-size(6), type::binary-size(1),
      strike::binary-size(8)>> = symbol

    root =
      if String.valid?(root) do
        String.trim_trailing(root)
      else
        root
      end

    if root == "" do
      {:error, {:invalid_length, symbol}}
    else
      {:ok, root, expiry, type, strike}
    end
  end

  defp fetch_option_type("C"), do: {:ok, "CALL"}
  defp fetch_option_type("P"), do: {:ok, "PUT"}
  defp fetch_option_type(other), do: {:error, {:invalid_option_type, other}}

  defp fetch_expiry(<<year::binary-size(2), month::binary-size(2), day::binary-size(2)>> = part) do
    if digits_only?(part) do
      case Date.new(
             2000 + String.to_integer(year),
             String.to_integer(month),
             String.to_integer(day)
           ) do
        {:ok, date} -> {:ok, date}
        {:error, :invalid_date} -> {:error, {:invalid_date, part}}
      end
    else
      {:error, {:invalid_date, part}}
    end
  end

  # The strike field is the dollar value in thousandths: 00180000 is
  # 180.00. Reporting keeps two decimal places unless a sub-cent digit
  # is present, which is kept exact.
  defp fetch_strike(part) do
    if digits_only?(part) do
      <<whole::binary-size(5), fraction::binary-size(3)>> = part
      <<cents::binary-size(2), thousandths::binary-size(1)>> = fraction

      fraction =
        if thousandths == "0" do
          cents
        else
          cents <> thousandths
        end

      {:ok, Decimal.new(whole <> "." <> fraction)}
    else
      {:error, {:invalid_strike, part}}
    end
  end

  defp digits_only?(<<>>), do: true
  defp digits_only?(<<digit, rest::binary>>) when digit in ?0..?9, do: digits_only?(rest)
  defp digits_only?(_), do: false
end
