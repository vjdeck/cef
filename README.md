# vjdeck/cef

[VJDeck](https://github.com/vjdeck/app)에 넣는 CEF(Chromium Embedded Framework)를 직접 패치하고 빌드하는 저장소입니다.

Chromium 소스는 여기에 담지 않습니다. 이 저장소에는 다음만 둡니다.

- `patches/`: CEF/Chromium에 적용하는 VJDeck 패치
- `scripts/`: 체크아웃·패치·빌드·패키징 스크립트
- Releases: 빌드한 macOS arm64 바이너리 배포본 (`scripts/fetch-cef.sh`가 받아 갑니다)

## 왜 직접 빌드하나

1. **웹 영상을 덱으로 바로 보내기.** 지금은 페이지의 `<video>`를 미러 팝업에 다시 그려서
   CEF OSR 화면 전체(`OnAcceleratedPaint`)를 받습니다. 그 과정에서 JS 단계와 페이지 합성이
   두 번 끼어서 프레임이 빠집니다. Chromium 안에서는 영상 프레임이 이미 IOSurface 기반
   SharedImage로 있고, 비디오 요소는 자기 전용 프레임 싱크로 viz에 프레임을 제출합니다.
   그 프레임을 브라우저 프로세스로 넘기는 CEF API를 추가합니다.
2. **코덱.** 공식 CEF 빌드에는 H.264/AAC가 없어서 OBS의 CEF 바이너리를 써 왔습니다.
   직접 빌드하면 `proprietary_codecs=true ffmpeg_branding=Chrome`으로 켤 수 있습니다.
3. **Chromium 버전.** OBS CEF는 Chromium 150에 머물러 있습니다. 직접 빌드하면 지원 중인 CEF 브랜치를 따라갈 수 있습니다.

## 계획

| 단계 | 내용 |
|---|---|
| 0 | 패치 없이 CEF 브랜치를 빌드하고 VJDeck에 넣어 OBS CEF와 똑같이 동작하는지 확인 (코덱, 샌드박스, OSR zero-copy) |
| 1 (A1) | 지정한 `<video>`의 프레임 싱크를 viz `FrameSinkVideoCapturer`로 잡고 `CefRenderHandler`에 영상 프레임 콜백(IOSurface, pts, 색공간) 추가. viz 안에서 GPU 복사 1회 |
| 2 (A2, 필요할 때만) | 복사 없이 디코더가 만든 SharedImage의 IOSurface를 그대로 내보냄 |

패치는 Chrome 릴리스(약 4주)마다 리베이스해야 하므로 작게 유지합니다.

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
