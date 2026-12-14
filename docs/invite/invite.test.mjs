import assert from "node:assert/strict";
import test from "node:test";
import { inviteInstall } from "./invite.mjs";

test("주소의 초대 코드를 설치 명령과 채팅 요청에 넣는다", () => {
  const install = inviteInstall("?code=76B04DB12A9F", true);
  assert.equal(install.code, "76B04DB12A9F");
  assert.match(
    install.command,
    /scripts\/install\.sh \| LOUNGE_INVITE=76B04DB12A9F bash$/,
  );
  assert.ok(install.prompt.includes(install.command));
});

test("대문자 16진수 12자리 코드만 명령에 넣는다", () => {
  for (const query of [
    "",
    "?code=76B04DB12A9F%0A",
    "?code=76b04db12a9f",
    "?code=76B04DB12A9",
    "?code=76B04DB12A9FG",
    "?code=G6B04DB12A9F",
    "?code=ABC%24%28whoami%29",
    "?code=" + "A".repeat(25),
    "?code=76B04DB12A9F&code=76B04DB12A9E",
  ]) {
    const install = inviteInstall(query, true);
    assert.equal(install.code, null);
    assert.doesNotMatch(install.command, /LOUNGE_INVITE/);
    assert.doesNotMatch(install.prompt, /LOUNGE_INVITE/);
  }
});

test("이벤트 종료 뒤 기존 초대 링크로도 일반 설치가 가능하다", () => {
  const install = inviteInstall("?code=76B04DB12A9F", false);
  assert.equal(install.code, null);
  assert.match(install.command, /scripts\/install\.sh \| bash$/);
  assert.ok(install.prompt.includes(install.command));
});

test("플레이 영상·포스터·GIF는 칸 폭을 넘지 않는 CSS를 쓴다", async () => {
  const { readFile } = await import("node:fs/promises");
  const css = await readFile(new URL("./invite.css", import.meta.url), "utf8");
  // iOS WebKit은 고정 width(356px)+max-width:100%만으로는 칸을 넘는다.
  assert.match(
    css,
    /\.gameplay video,\s*\.gameplay img\s*\{[^}]*width:\s*min\(100%,\s*356px\)/,
  );
  assert.match(
    css,
    /\.gameplay\s*\{[^}]*grid-template-columns:\s*minmax\(0,\s*1fr\)/,
  );
});
