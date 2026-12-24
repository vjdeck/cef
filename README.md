# vjdeck/cef

[VJDeck](https://github.com/vjdeck/app)에 넣는 CEF(Chromium Embedded Framework)를 직접 패치하고 빌드하는 저장소입니다.

Chromium 소스는 여기에 담지 않습니다. 이 저장소에는 다음만 둡니다.

- `patches/`: CEF/Chromium에 적용하는 VJDeck 패치
- `scripts/`: 체크아웃·패치·빌드·패키징 스크립트
- Releases: 빌드한 macOS arm64 바이너리 배포본 (`scripts/fetch-cef.sh`가 받아 갑니다)

## 왜 직접 빌드하나

1. **웹 영상을 덱으로 바로 보내기.** 전에는 페이지의 `<video>`를 미러 팝업에 다시 그려서
   CEF OSR 화면 전체(`OnAcceleratedPaint`)를 받았습니다. 그 과정에서 JS 단계와 페이지 합성이
   두 번 끼어서 프레임이 빠집니다. Chromium 안에서는 영상 프레임이 이미 IOSurface 기반
   SharedImage로 있고, 비디오 요소는 자기 전용 프레임 싱크로 viz에 프레임을 제출합니다.
   그 프레임을 브라우저 프로세스로 넘기는 CEF API를 추가합니다.
2. **코덱.** 공식 CEF 빌드에는 H.264/AAC가 없어서 OBS의 CEF 바이너리를 써 왔습니다.
   직접 빌드하면 `proprietary_codecs=true ffmpeg_branding=Chrome`으로 켤 수 있습니다.
3. **Chromium 버전.** OBS CEF는 Chromium 150에 머물러 있습니다. 직접 빌드하면 지원 중인 CEF 브랜치를 따라갈 수 있습니다.

## 계획

| 단계 | 내용 |
|---|---|
| 0 (완료) | 패치 없이 CEF 브랜치를 빌드하고 VJDeck에 넣어 OBS CEF와 똑같이 동작하는지 확인 (코덱, 샌드박스, OSR zero-copy) |
| 1 (A1, 완료) | 지정한 `<video>`의 프레임 싱크를 viz `FrameSinkVideoCapturer`로 잡아 새 CEF API(`CefBrowserHost::StartVideoExport`)로 IOSurface 프레임을 넘김. viz 패치 없음, GPU 작업은 viz 안에서만. 설계: [docs/design-video-frame-export.md](docs/design-video-frame-export.md) |
| 1b (완료) | 숨긴 `<video>`(`display:none`, `visibility:hidden`, 0×0 등)와 같은 출처 iframe 안 영상도 내보냄. 그래서 VJDeck은 영상용 미러 없이 export만 씀. 설계: [docs/design-video-export-only.md](docs/design-video-export-only.md) |
| 2 (A2, 완료) | 복사 없이 디코더가 만든 NV12 IOSurface를 그대로 내보냄(`allow_decoded_pictures`). 8비트 BT.709가 아니거나 다른 것을 함께 그려야 하는 프레임은 1의 방식으로 돌아감. 설계: [docs/design-decoded-pictures.md](docs/design-decoded-pictures.md) |

패치는 Chrome 릴리스(약 4주)마다 리베이스해야 하므로 작게 유지합니다.

### 패치 구성

- `patches/cef/*.patch`: CEF 트리(`src/cef`) 변경. 번호 순서대로 쌓이는 패치이고 `git -C chromium_git/chromium/src/cef apply -p0`로 적용합니다.
- `patches/chromium/*.patch`: Chromium 변경. `src/cef/patch/patches/`로 복사하면 CEF 패치가 `patch.cfg` 맨 끝에 등록한 항목대로 CEF patcher가 적용합니다.
  - Chromium 패치마다 그것을 등록하는 CEF 패치가 정확히 하나 있습니다. 둘을 한 단계로 묶어 `scripts/apply-patches.sh`가 적용합니다.
  - CEF patcher는 패치마다 따로 "이미 적용됨"을 판정하므로, 뒤의 Chromium 패치는 앞 패치 hunk의 바뀐 줄과 문맥 줄을 건드리지 않게 만듭니다([docs/design-video-export-only.md](docs/design-video-export-only.md) 2.6절).
- `scripts/apply-patches.sh`는 다시 돌려도 안전합니다. `src/cef`가 앞의 몇 단계까지 적용된 상태인지 임시 인덱스에서 판정해 나머지만 적용하고, 그 밖의 상태면 아무것도 바꾸지 않고 실패합니다.
- 적용 뒤 `cef_create_projects.sh`를 돌리면 번역 파일 생성과 패치 적용이 함께 됩니다.

## 빌드

```sh
scripts/checkout.sh 8195          # Chromium + CEF 체크아웃 (빌드 안 함)
scripts/build.sh dev              # 개발용: out/Dev_GN_arm64
scripts/build.sh official         # 배포용: out/Release_GN_arm64 + dist/ 배포본
```

| 모드 | 설정 | 용도 |
|---|---|---|
| `dev` | 공식 빌드 끔(LTO/PGO 없음), 심볼 없음, Release | 패치 작성·테스트. 링크가 빠르고 증분 빌드가 짧음 |
| `official` | 공식 빌드(LTO + PGO), `symbol_level=1`, 최소 배포본 생성 | 릴리스 |

두 모드 모두 `proprietary_codecs=true ffmpeg_branding=Chrome`(H.264/AAC)이고 Debug 빌드는 하지 않습니다.
out 디렉터리가 달라서 서로의 빌드 결과를 무효화하지 않습니다. 기본 타깃은 `cefclient`이고, 뒤에 ninja 타깃을 넘겨 바꿀 수 있습니다.

## 빌드 환경

- Apple Silicon Mac, Xcode, git-lfs (`brew install git-lfs && git lfs install --skip-repo`)
- 대소문자를 구분하지 않는 APFS 볼륨, 여유 공간 200GB 이상 권장 (Chromium 소스 + 빌드 결과물)
- 빌드 볼륨은 Spotlight 색인을 끕니다 (`sudo mdutil -i off <볼륨>`)

GitHub Actions 러너로는 디스크와 시간이 모자라므로 로컬에서 빌드해 Releases에 올립니다.

## 릴리스

```sh
scripts/package.sh ../dist/cef_binary_<버전>_macosarm64_minimal ../dist   # → ../dist/cef_binary_<버전>_macosarm64_vjdeck.tar.xz
```

`build.sh official`은 배포본을 저장소 위 폴더의 `dist/`(`CEF_BUILD_ROOT`를 정했으면 그 아래 `dist/`)에 둡니다.
VJDeck의 `scripts/fetch-cef.sh`는 `_vjdeck.tar.xz`를 받아 `.cef/`에 풀기만 합니다. 이 묶음에는 `Versions/A` 구조로 바꾼
framework, Release arm64로 미리 빌드한 `libcef_dll_wrapper.a`, 헤더, `LICENSE.txt`, `CREDITS.html`이 들어 있어
VJDeck 쪽에는 CMake와 Ninja가 필요 없습니다. `package.sh`는 wrapper를 빌드하므로 CMake와 Ninja가 필요합니다
(`brew install cmake ninja`). 릴리스에는 이 묶음과 함께 minimal 배포본 zip과 심볼 zip을 올리고, VJDeck의
`fetch-cef.sh`에서 릴리스 태그, CEF 버전, 묶음의 SHA-256을 바꿉니다.
