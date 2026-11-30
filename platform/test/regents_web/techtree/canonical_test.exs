defmodule RegentsWeb.Techtree.CanonicalTest do
  use ExUnit.Case, async: true

  alias Regents.Techtree.Canonical

  test "orders object names by UTF-16 code units, including surrogate pairs" do
    keys = ["\uFFFF", "🚀a", "🚀", "\uE000", "z"]

    assert Canonical.encode(Map.new(keys, &{&1, 0})) ==
             {:ok, ~s({"z":0,"🚀":0,"🚀a":0,"\uE000":0,"\uFFFF":0})}
  end

  test "uses the five short escapes and lowercase unicode escapes for every other C0 byte" do
    controls = :erlang.list_to_binary(Enum.to_list(0..31))

    expected =
      ~S("\u0000\u0001\u0002\u0003\u0004\u0005\u0006\u0007\b\t\n\u000b\f\r\u000e\u000f) <>
        ~S(\u0010\u0011\u0012\u0013\u0014\u0015\u0016\u0017\u0018\u0019\u001a\u001b\u001c\u001d\u001e\u001f")

    assert Canonical.encode(controls) == {:ok, expected}
  end

  test "escapes quotes and backslashes and preserves solidus, DEL and Unicode bytes" do
    assert Canonical.encode("\"\\/\x7Fé🚀") == {:ok, ~S("\"\\/) <> "\x7Fé🚀\""}
    assert Canonical.encode("abcdé\"x") == {:ok, ~S("abcdé\"x")}
    assert Canonical.encode(%{"e\u0301" => 1, "é" => 2}) == {:ok, ~s({"e\u0301":1,"é":2})}
  end

  test "uses ECMAScript decimal and exponent boundaries and canonicalizes signed zero" do
    for {number, bytes} <- [
          {-0.0, "0"},
          {1.0, "1"},
          {1.0e20, "100000000000000000000"},
          {1.0e21, "1e+21"},
          {1.0e-6, "0.000001"},
          {1.0e-7, "1e-7"},
          {-1.25e21, "-1.25e+21"}
        ] do
      assert Canonical.encode(number) == {:ok, bytes}
    end
  end

  test "uses the shortest round-trippable spelling at the binary64 extremes" do
    # Construct the exact IEEE 754 inputs without parsing a decimal first.
    for {bits, bytes} <- [
          {0x0000000000000001, "5e-324"},
          {0x8000000000000001, "-5e-324"},
          {0x000FFFFFFFFFFFFF, "2.225073858507201e-308"},
          {0x7FEFFFFFFFFFFFFF, "1.7976931348623157e+308"}
        ] do
      <<number::float-64>> = <<bits::64>>
      assert Canonical.encode(number) == {:ok, bytes}
    end
  end

  test "represents integers on both sides of 2^53 as binary64 numbers" do
    for {integer, bytes} <- [
          {9_007_199_254_740_991, "9007199254740991"},
          {9_007_199_254_740_992, "9007199254740992"},
          {9_007_199_254_740_993, "9007199254740992"},
          {9_007_199_254_740_994, "9007199254740994"},
          {-9_007_199_254_740_993, "-9007199254740992"}
        ] do
      assert Canonical.encode(integer) == {:ok, bytes}
    end
  end

  test "recursively sorts objects while retaining array order and JSON literals" do
    value = %{"z" => [], "a" => [false, %{"c" => nil, "b" => [true, %{}]}, false]}

    assert Canonical.encode(value) ==
             {:ok, ~s({"a":[false,{"b":[true,{}],"c":null},false],"z":[]})}
  end

  test "rejects a number outside the finite binary64 range even when nested" do
    for number <- [Integer.pow(10, 400), -Integer.pow(10, 400)] do
      assert Canonical.encode(%{"a" => [number]}) == {:error, :unrepresentable_number}
    end
  end

  test "rejects non-JSON values, non-string names and ill-formed UTF-8" do
    for invalid <- [
          :atom,
          {:a, 1},
          [1 | 2],
          [1, 2 | 3],
          ~D[2026-11-21],
          %{key: "value"},
          %{<<255>> => 1},
          <<255>>,
          <<"abc", 255>>,
          <<"abcd", 255>>,
          <<0xC0, 0xAF>>,
          <<0xF4, 0x90, 0x80, 0x80>>,
          <<0xED, 0xA0, 0x80>>,
          <<1::1>>
        ] do
      assert Canonical.encode([%{"nested" => invalid}]) == {:error, :unsupported_value}
    end
  end

  test "encode! returns the same bytes and raises on an unsupported value" do
    assert Canonical.encode!(["a", 1.0]) == ~s(["a",1])
    assert_raise ArgumentError, ~r/unsupported_value/, fn -> Canonical.encode!(:atom) end
  end
end
