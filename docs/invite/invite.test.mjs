import assert from "node:assert/strict";
import test from "node:test";
import { inviteInstall } from "./invite.mjs";

test("주소의 초대 코드를 설치 명령과 채팅 요청에 넣는다", () => {
  const install = inviteInstall("?code=AbC-123", true);
  assert.equal(install.code, "AbC-123");
  assert.match(
    install.command,
    /scripts\/install\.sh \| LOUNGE_INVITE=AbC-123 bash$/,
  );
  assert.ok(install.prompt.includes(install.command));
});

test("설치 스크립트가 받는 코드만 명령에 넣는다", () => {
  for (const query of [
    "",
    "?code=ABC%0A",
    "?code=ABC%24%28whoami%29",
    "?code=" + "A".repeat(25),
    "?code=ABC&code=DEF",
  ]) {
    const install = inviteInstall(query, true);
    assert.equal(install.code, null);
    assert.doesNotMatch(install.command, /LOUNGE_INVITE/);
    assert.doesNotMatch(install.prompt, /LOUNGE_INVITE/);
  }
});

test("이벤트 종료 뒤 기존 초대 링크로도 일반 설치가 가능하다", () => {
  const install = inviteInstall("?code=ABC123", false);
  assert.equal(install.code, null);
  assert.match(install.command, /scripts\/install\.sh \| bash$/);
  assert.ok(install.prompt.includes(install.command));
});
