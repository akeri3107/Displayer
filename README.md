# Displayer

외장 모니터의 밝기와 입력 소스, HDR·SDR 모드와 색상 프로필을 관리하는 macOS 메뉴 막대 앱입니다. 지원 기능은 모니터와 연결 방식에 따라 다릅니다.

## 빌드

Apple Silicon Mac과 macOS 27.2 SDK를 포함한 Xcode가 필요합니다.

```sh
./Scripts/build-app.sh
```

생성된 앱은 `build/Displayer.app`에 있습니다. 읽기 전용으로 점검하려면 `open -n build/Displayer.app --args --read-only`를 실행하세요. 이 스크립트는 앱을 임시 서명합니다.

## 라이선스

[MIT 라이선스](LICENSE)와 [제3자 고지](THIRD_PARTY_NOTICES.md)를 참고하세요.
