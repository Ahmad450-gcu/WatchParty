import { expect, it } from "vitest";
import { invitePage } from "../src/pages";

const room = { name: "Film night", members: 2, code: "ABCDEFGH" };

it("offers the app on the invite page once there is a download address", async () => {
  const html = await invitePage("token", room, "https://example.com/get?a=1&b=2").text();
  expect(html).toContain('<a href="https://example.com/get?a=1&#38;b=2">Get the app</a>');
});

it("leaves the download out when there is none", async () => {
  expect(await invitePage("token", room).text()).not.toContain("Get the app");
});
