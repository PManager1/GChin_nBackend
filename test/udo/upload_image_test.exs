defmodule Udo.Upload.UploadImageTest do
  use ExUnit.Case, async: true

  import Udo.ChatFixtures

  alias Udo.Upload.UploadImage

  @moduletag :tmp_dir

  describe "build_key/3" do
    test "uses the given name and the file's lowercased extension" do
      assert UploadImage.build_key("IMG_1.JPG", "messages", "UDO-A1B2C3_1728135960123") ==
               "messages/UDO-A1B2C3_1728135960123.jpg"
    end

    test "strips unsafe characters from the name" do
      assert UploadImage.build_key("a.png", "messages", "../UDO A1/x") == "messages/UDOA1x.png"
    end

    test "generates <ms>-<random> without a name" do
      assert UploadImage.build_key("a.png", "Brands") =~ ~r/\ABrands\/\d+-[0-9a-f]{8}\.png\z/
    end
  end

  describe "upload/3" do
    test "stores the bytes unchanged under the given name (keeps EXIF/GPS)", %{tmp_dir: dir} do
      stub_r2!()
      bytes = <<0xFF, 0xD8, 0xFF, 0xE1>> <> "Exif-with-GPS" <> :crypto.strong_rand_bytes(64)

      assert {:ok, "https://r2.test/messages/UDO-ABC123_42.jpg"} =
               UploadImage.upload(image_upload(dir, bytes), "messages", filename: "UDO-ABC123_42")

      assert_received {:r2, "PUT", "messages/UDO-ABC123_42.jpg", ^bytes}
    end

    test "rejects files over max_bytes before uploading", %{tmp_dir: dir} do
      stub_r2!()

      assert {:error, :too_large} =
               UploadImage.upload(image_upload(dir, String.duplicate("x", 11)), "messages",
                 max_bytes: 10
               )

      refute_received {:r2, _, _, _}
    end

    test "rejects types outside allowed_types", %{tmp_dir: dir} do
      upload = image_upload(dir, "gif", content_type: "image/gif", filename: "a.gif")

      assert {:error, :unsupported_type} =
               UploadImage.upload(upload, "messages", allowed_types: ["image/jpeg"])
    end

    test "existing callers without options still work", %{tmp_dir: dir} do
      stub_r2!()
      assert {:ok, "https://r2.test/Brands/" <> _} = UploadImage.upload(image_upload(dir), nil)
    end
  end
end
