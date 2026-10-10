defmodule UdoWeb.UploadImageControllerTest do
  use UdoWeb.ConnCase, async: true

  import Udo.ChatFixtures

  @moduletag :tmp_dir

  defp authed(conn, user) do
    put_req_header(conn, "authorization", "Bearer " <> Udo.Accounts.generate_user_session_token(user))
  end

  test "needs a signed-in user", %{conn: conn, tmp_dir: dir} do
    conn |> post(~p"/api/v1/upload/image", %{"image" => image_upload(dir)}) |> json_response(401)
  end

  test "uploads into the given folder", %{conn: conn, tmp_dir: dir} do
    stub_r2!()

    %{"url" => url} =
      conn
      |> authed(user!())
      |> post(~p"/api/v1/upload/image", %{"image" => image_upload(dir), "folder" => "Deliveries"})
      |> json_response(200)

    assert url =~ ~r{\Ahttps://r2\.test/Deliveries/.+\.jpg\z}
  end

  test "refuses other file types and files over 10 MB", %{conn: conn, tmp_dir: dir} do
    gif = image_upload(dir, "gif", content_type: "image/gif", filename: "a.gif")

    assert %{"error" => "unsupported_type"} =
             conn |> authed(user!()) |> post(~p"/api/v1/upload/image", %{"image" => gif}) |> json_response(422)

    big = image_upload(dir, :binary.copy("x", 10_000_001))

    assert %{"error" => "too_large"} =
             conn |> authed(user!()) |> post(~p"/api/v1/upload/image", %{"image" => big}) |> json_response(422)

    refute_received {:r2, _, _, _}
  end
end
