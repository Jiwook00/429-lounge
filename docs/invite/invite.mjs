const repository = "https://raw.githubusercontent.com/Jiwook00/429-lounge/main";
const installGuide = `${repository}/docs/install.md`;

export function inviteInstall(search, eventOpen) {
  const codes = new URLSearchParams(search).getAll("code");
  // 서버가 발급하는 대문자 16진수 12자리 형식만 받는다.
  const code =
    eventOpen && codes.length === 1 && /^[A-F0-9]{12}$/.test(codes[0])
      ? codes[0]
      : null;
  const command = `curl -fsSL ${repository}/scripts/install.sh | ${code ? `LOUNGE_INVITE=${code} ` : ""}bash`;
  const prompt = `${installGuide} 읽고 그대로 429 Lounge 설치해줘. 설치 단계에 아래 명령을 사용해줘.\n\n${command}`;
  return { code, command, prompt };
}

if (typeof document !== "undefined") {
  const eventOpen = document.body.dataset.eventOpen === "true";
  const install = inviteInstall(location.search, eventOpen);
  const line = document.querySelector("#install-command");
  line.textContent = install.command;
  if (install.code) {
    const code = document.querySelector("#invite-code");
    code.textContent = install.code;
    document.querySelector("#invite-reward").hidden = false;
  } else if (!eventOpen) {
    document.querySelector("#event-closed").hidden = false;
  } else if (new URLSearchParams(location.search).has("code")) {
    document.querySelector("#invalid-code").hidden = false;
  }

  const status = document.querySelector("#copy-status");
  const fallback = document.querySelector("#copy-fallback");
  for (const button of document.querySelectorAll("[data-copy]")) {
    button.hidden = false;
    button.addEventListener("click", async () => {
      const value = install[button.dataset.copy];
      try {
        await navigator.clipboard.writeText(value);
        fallback.hidden = true;
        status.textContent = "복사했어요.";
      } catch {
        fallback.value = value;
        fallback.hidden = false;
        fallback.focus();
        fallback.select();
        status.textContent = "텍스트를 직접 복사해 주세요.";
      }
    });
  }

  const gameplay = document.querySelector(".gameplay video");
  if (gameplay) {
    const gif = gameplay.querySelector("img");
    if (matchMedia("(prefers-reduced-motion: reduce)").matches) {
      const poster = new Image(gif.width, gif.height);
      poster.src = gameplay.poster;
      poster.alt = gif.alt;
      gameplay.replaceWith(poster);
    } else {
      // 브라우저가 두 영상 소스를 모두 재생할 수 없으면 GIF를 꺼낸다.
      const showGif = () => gameplay.replaceWith(gif);
      gameplay.addEventListener("error", showGif, { once: true });
      gameplay
        .querySelector("source:last-of-type")
        .addEventListener("error", showGif, { once: true });
      if (
        gameplay.error ||
        gameplay.networkState === gameplay.NETWORK_NO_SOURCE
      ) {
        showGif();
      }
    }
  }
}
