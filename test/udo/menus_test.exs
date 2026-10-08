defmodule Udo.MenusTest do
  use ExUnit.Case, async: true

  alias Udo.Menus

  @brand "b1"
  @samples Path.expand("../../z_store__Json", __DIR__)

  defp sample(file), do: @samples |> Path.join(file) |> File.read!() |> Jason.decode!() |> Map.fetch!("menu")
  defp duplicates(built), do: Enum.filter(built.warnings, &(&1.type == "duplicate"))

  describe "build_menu/2 with buffalo-wild-wings.json" do
    setup do
      %{built: Menus.build_menu(sample("buffalo-wild-wings.json"), @brand)}
    end

    test "keeps the file's section order", %{built: built} do
      assert [%{name: "MATCHDAY MENU", position: 0}, %{name: "VALUE BUNDLES", position: 1} | _] = built.aisles
      assert Enum.map(built.aisles, & &1.position) == Enum.to_list(0..(length(built.aisles) - 1))
    end

    test "merges the second DRY RUBS into the first and reports 5 differing duplicates", %{built: built} do
      assert Enum.count(built.aisles, &(&1.name == "DRY RUBS")) == 1
      assert length(built.aisles) == 16
      assert [%{type: "merged_section", section: "DRY RUBS"}] = Enum.filter(built.warnings, &(&1.type == "merged_section"))

      dups = duplicates(built)
      assert length(dups) == 5
      assert Enum.all?(dups, &(&1.differs == ["description", "image"]))
    end

    test "builds per-brand ids from section and name slugs", %{built: built} do
      first = hd(built.products)
      assert String.starts_with?(first.id, "prod_b1_matchday_menu_")
      assert hd(built.links).brand_aisle_id == "aisle_b1_matchday_menu"
    end
  end

  describe "build_menu/2 with alfreda3.json" do
    setup do
      %{built: Menus.build_menu(sample("alfreda3.json"), @brand)}
    end

    test "reports one warning per dropped copy: 19 identical, 2 that differ in price", %{built: built} do
      dups = duplicates(built)
      assert length(dups) == 21
      assert Enum.count(dups, &(&1.differs == [])) == 19

      assert [%{differs: ["price"], dropped: %{price: 15.4075}} | _] =
               Enum.filter(dups, &(&1.name == "Sparkling Water - San Pellegrino"))
    end

    test "carries modifier_data onto the product rows", %{built: built} do
      wings = Enum.find(built.products, &(&1.name == "Signature Crispy Wings"))
      assert %{"groups" => [%{"name" => "Ranch or Blue Cheese?"} | _]} = wings.modifier_data
      assert length(built.products) == 51 - 21
    end
  end

  describe "build_menu/2 edge cases" do
    test "a blank section becomes Menu and nameless items are skipped with a warning" do
      built =
        Menus.build_menu(
          [%{"category" => "  ", "items" => [%{"name" => "Fries", "price" => "3.5"}, %{"name" => ""}]}],
          @brand
        )

      assert [%{name: "Menu", id: "aisle_b1_menu"}] = built.aisles
      assert [%{id: "prod_b1_menu_fries", category_id: nil}] = built.products
      assert [%{price: price, position: 0}] = built.links
      assert Decimal.equal?(price, Decimal.new("3.5"))
      assert [%{type: "no_name", section: "Menu"}] = built.warnings
    end

    test "three copies of one item give two warnings and item positions stay contiguous" do
      items = [%{"name" => "A"}, %{"name" => "A"}, %{"name" => "B"}, %{"name" => "A"}]
      built = Menus.build_menu([%{"category" => "S", "items" => items}], @brand)

      assert length(duplicates(built)) == 2
      assert Enum.map(built.links, & &1.position) == [0, 1]
    end

    test "a stray category_id is never carried onto menu products" do
      built = Menus.build_menu([%{"category" => "S", "category_id" => "cat_x", "items" => [%{"name" => "A"}]}], @brand)
      assert [%{category_id: nil}] = built.products
    end
  end
end
