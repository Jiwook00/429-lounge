# 초대 안내 페이지

공유 주소는 `https://jiwook00.github.io/429-lounge/invite/?code=76B04DB12A9F`이다.

저장소 Settings → Pages → Source에서 GitHub Actions를 선택한 뒤 Actions의 **Invite Pages**를 `main`에서 실행한다. 이후 관련 파일이 `main`에 반영되면 자동으로 다시 배포한다. 초대 이벤트 공개는 설치 스크립트(#68)와 앱의 초대 수령(#67)이 배포된 뒤 진행한다.

이벤트를 서버에서 끈 뒤 `index.html`의 `data-event-open`을 `false`로 바꾸고 배포한다. 기존 링크에는 종료 문구와 일반 설치 명령이 나온다. 이벤트 재개 시 `true`로 바꾼다.

주소와 명령 처리는 `node --test docs/invite/invite.test.mjs`로 확인한다.
