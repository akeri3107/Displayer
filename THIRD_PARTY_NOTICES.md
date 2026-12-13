# 참고 소스와 라이선스

## 직접 참고한 구현

- [m1ddc ioregistry.m](https://github.com/waydabber/m1ddc/blob/main/sources/ioregistry.m), [i2c.m](https://github.com/waydabber/m1ddc/blob/main/sources/i2c.m), [i2c.h](https://github.com/waydabber/m1ddc/blob/main/headers/i2c.h): 화면별 anchor, MCDP29xx 라우팅, 조회 패킷·ABI. [MIT 원문](https://github.com/waydabber/m1ddc/blob/main/LICENSE).
- [MonitorControl Arm64DDC.swift](https://github.com/MonitorControl/MonitorControl/blob/main/MonitorControl/Support/Arm64DDC.swift): IOAV ABI·주소·읽기 오프셋·DDC 응답 체크섬. [MIT 원문](https://github.com/MonitorControl/MonitorControl/blob/main/License.txt). 소스 고지: Copyright © MonitorControl. @JoniVR, @theOneyouseek, @waydabber and others.
- [AppleSiliconDDC.swift](https://github.com/waydabber/AppleSiliconDDC/blob/main/Sources/AppleSiliconDDC/AppleSiliconDDC.swift): 서비스 매핑과 Swift 전송 방식 비교. [MIT 원문](https://github.com/waydabber/AppleSiliconDDC/blob/main/LICENSE).
- [Fastfetch displayserver_apple.c](https://github.com/fastfetch-cli/fastfetch/blob/dev/src/detection/displayserver/displayserver_apple.c): 읽기 전용 HDR Boolean 함수의 선언과 SkyLight 이름. [MIT 원문](https://github.com/fastfetch-cli/fastfetch/blob/dev/LICENSE).

## MIT 고지

해당 고지는 각 참고 프로젝트의 코드·상당 부분을 재사용하는 경우에도 보존해야 한다.

```text
MIT License

m1ddc: Copyright (c) 2021 waydabber
MonitorControl: Copyright © 2017
AppleSiliconDDC: Copyright (c) 2021 Istvan T.
Fastfetch: Copyright (c) 2021-2023 Linus Dierheimer
Fastfetch: Copyright (c) 2022-2026 Carter Li

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## 조사만 한 프로젝트

DDC 간격·null 응답·재시도 조사를 위해 [ddcutil tuned_sleep.c](https://github.com/rockowitz/ddcutil/blob/master/src/base/tuned_sleep.c), [ddc_packet_io.c](https://github.com/rockowitz/ddcutil/blob/master/src/ddc/ddc_packet_io.c), [ddc_packets.c](https://github.com/rockowitz/ddcutil/blob/master/src/base/ddc_packets.c)를 읽었다. 해당 소스의 라이선스 표기는 GPL-2.0-or-later다. 소스 본문·함수를 복사하거나 링크하지 않았고 외부 의존성을 추가하지 않았다. 프로토콜 시간/오류에 대한 근거로만 사용하며 Swift 읽기 세션은 이 프로젝트의 총 3회 정책에 맞게 독립 구현했다.

IOAVServiceCopyEDID의 함수 서명은 [zhuowei 비공개 헤더](https://gist.github.com/zhuowei/223e449a90a32eefd2c3244e252818d1)와 [Wine 패치의 ABI 선언](https://list.winehq.org/hyperkitty/list/wine-gitlab%40list.winehq.org/thread/5KZVTLSHTE2HKZLAOXQH7HDMAR2C6C4B/)을 교차 확인했다. 두 소스의 함수 본문·매칭 알고리즘은 복사하지 않았다. 별도 EDID 매칭은 정확한 식별 바이트 비교와 양쪽 고유성 확인으로 구현했다.

[alin23/mac-utils](https://github.com/alin23/mac-utils/blob/main/LICENSE), [Lunar](https://github.com/alin23/Lunar/blob/master/LICENSE)는 허용 라이선스 원문과 구현을 조사했다. 현재 CLI에 MonitorPanel·HDR 변경·ICC 변경 소스는 도입하지 않았다. BetterDisplay는 기능 비교 대상으로만 조사했다.

## 밝기·LG ALT·HDR 전환

LG ALT의 고정 소스 주소와 VCP 값은 MIT 라이선스의 [m1ddc](https://github.com/waydabber/m1ddc) 및 [LG 입력 전환 예시](https://github.com/meer-cha/lg-input-switch)를 참고했다. MonitorPanel의 모드 선택은 [mac-utils의 ToggleHDR](https://github.com/alin23/mac-utils/blob/main/ToggleHDR.swift) 사용 예를 확인했다. 외부 구현 코드는 복사하지 않았다. 프로필 적용은 설치된 Apple ColorSync SDK의 공개 API와 현재 사용자·호스트 기본 범위를 사용한다.

HDR 밝기에는 설치된 macOS의 DisplaysExt에서 확인한 DisplayServices 사용자 밝기 경로를 사용한다. [BetterDisplay의 외부 HDR 디스플레이 밝기 설명](https://betterdisplay.pro/guide/faq/brightness/sdr-brightness-in-hdr/)에서 시스템 슬라이더의 의미를 참고했다. 외부 코드는 도입하지 않았다.
