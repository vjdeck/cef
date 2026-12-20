# 웹 `<video>`를 export만으로 덱에 보내기 (video 미러 폴백 제거 설계)

- 대상: CEF branch 8195 (CEF 160.1.0, Chromium 160.0.8195.19), macOS arm64. A1([`design-video-frame-export.md`](design-video-frame-export.md))의 후속입니다.
- 작성: 2026-12-20. 소스를 먼저 읽었고, 개발 빌드로 앱 실행 실험을 한 번 했습니다(9절).
- 상태: 초안. 두 패치는 개발 빌드에서 컴파일됐고 실측도 통과했습니다. Codex 리뷰 1라운드를 반영했습니다(9.1절, 10절). 배포용 빌드는 아직입니다.
- 줄 번호 기준은 `/Volumes/CEFBuild/chromium_git/chromium/src`입니다. 2.1–2.2와 4절의 Chromium 줄 번호는 A1 상태(CEF 패치 120개, `0001`, A1의 `vjdeck_video_export.patch`)에서 셌습니다. 여기서 바꾸지 않은 파일은 A1 문서와 줄 번호가 같습니다. `CEF:` 줄 번호는 이 저장소 HEAD의 패치를 모두 적용한 트리 기준입니다.
  - `C:`로 시작하면 Chromium `src/` 기준 경로입니다.
  - `CEF:`로 시작하면 `src/cef/` 기준 경로입니다.
  - `APP:`으로 시작하면 VJDeck PR #212 브랜치(`2cf01f13`) 기준 경로입니다. 이 코드는 아직 main에 없습니다.
- 패치:
  - [`patches/chromium/vjdeck_video_export_hidden.patch`](../patches/chromium/vjdeck_video_export_hidden.patch): 새 Chromium 패치입니다. A1의 [`vjdeck_video_export.patch`](../patches/chromium/vjdeck_video_export.patch)(3파일 +34/−2, 그대로) 위에 적용하며 5파일 +107/−2줄입니다.
  - [`patches/cef/0002-video-export-hidden-and-iframe.patch`](../patches/cef/0002-video-export-hidden-and-iframe.patch): 새 CEF 패치입니다. `0001` 위에 적용하며 8파일 +253/−88줄입니다. 공개 헤더 3파일은 주석만 바꾸고, `patch.cfg`에 새 Chromium 패치를 A1 항목 다음으로 등록합니다.
  - 적용 방법은 A1과 같습니다(`scripts/apply-patches.sh` 다음 `scripts/build.sh`). A1만 적용된 트리에서도 그대로 올라갑니다(10절).

## 0. 결론

**tracker가 고를 수 있는 `<video>`는 Canvas 모드를 빼고 전부 export만으로 덱에 보낼 수 있습니다. 따라서 video용 미러 폴백은 지울 수 있습니다.**

1. **숨김 영상**: 엔진 패치로 해결했습니다.
   - `display:none`에서 멈추는 원인은 cc가 video의 surface 참조를 빼는 것입니다. 페이지가 영상을 그리지 않으면 video의 cc 레이어가 레이어 트리에서 빠지고, 이때 surface 참조도 함께 빠집니다. 그러면 어떤 Display도 그 surface를 집계하지 않아 캡처러에 damage가 오지 않습니다(2.1).
   - 패치는 export 중에만 video의 현재 SurfaceId를 페이지 compositor가 계속 참조하게 합니다. Chromium에 원래 있는 `cc::ScopedKeepSurfaceAlive`를 씁니다. 그러면 viz는 이 surface를 "그리지 않은 참조 surface"로 집계하고, 캡처 요청도 실행됩니다. 화면 밖 스크롤이 지금 캡처되는 것과 같은 경로입니다. viz 패치는 필요 없습니다.
   - 실측(9절): 다음 경우 모두 숨긴 구간 내내 덱에 60/s로 들어왔습니다. 숨김 5종 측정은 1-step 99.6%, watchdog 기록 0건이었습니다.
     - `display:none`, `visibility:hidden`, 0×0, `content-visibility:hidden`, 컬링 범위 밖(30000px 아래로 스크롤)
     - same-origin iframe 안의 영상, 그 영상만 `display:none`, iframe 요소 자체를 `display:none`
     - 숨긴 채 MSE로 해상도가 바뀐 경우(같은 플레이어에서 720p→1080p)
2. **same-origin iframe**: CEF 렌더러의 요소 검사를 "같은 프레임"에서 "식이 DOM에 접근할 수 있는 같은 프로세스 자손 프레임까지"로 넓혔습니다(`0002`).
   - 앱은 tracker의 `ownerDocument === document` 조건 한 줄만 지우면 됩니다.
   - 앱이 자식 `CefFrame`을 찾아 따로 export하는 방식보다 훨씬 작습니다(3.1).
3. **cross-origin iframe(OOPIF)**: 지금도 export와 미러 **둘 다** 못 합니다. main frame의 tracker가 그 DOM에 닿지 못하기 때문입니다. 따라서 미러를 지워도 잃는 것이 없습니다.
   - 지원하려면 프레임별 tracker 주입, 프레임 식별, 후보 취합이 필요합니다. 앱 작업으로 약 600–1000줄, 3–5일로 봅니다(3.2). 이번 범위에서는 뺍니다.
4. **남는 폴백 사유**: 모두 엔진 수정, export 재시작, 마지막 프레임 유지 중 하나로 처리됩니다(4절).
   - 미러만 그릴 수 있고 export는 못 그리는 경우는 소스 기준으로 하나도 남지 않았습니다.
   - EME는 두 경로 모두 실측하지 않았습니다. 미러가 export보다 나을 근거는 없습니다(4.2).
5. **앱**:
   - 지울 것: watchdog, Recover 모드, handoff 게이트, 미러 억제, video용 미러 blit, video 감마 셰이더, CORS 프록시, A/B 스위치
   - 예상 규모: 약 1,400줄 삭제, 약 200줄 작성(5절)
   - 남길 것: Canvas 모드 미러(팝업, MirrorClient, GL blit), PreviewAtlas, rVFC(재생 범위 처리용)
6. **남는 것**:
   - Canvas 모드의 미러
   - OOPIF 영상(지금도 두 경로 모두 안 되고, 이번 변경으로도 바뀌지 않음)
   - EME(미확인)

## 1. 배경과 질문

PR #212 앱은 export가 프레임을 주지 않으면 미러로 돌아갑니다. 미러는 숨은 OSR 팝업의 WebGL canvas에 페이지 JS가 video를 blit하는 방식입니다. 미러로 돌아가는 경로는 셋입니다.

- tracker가 export 대상을 정하지 못할 때: iframe 영상, Canvas 모드, A/B 스위치 끔. `APP: Sources/WebBrowser/Resources/VideoTracker/WebBrowserVideoTracker+Output.js:86-111`
- export가 멈춤 상태나 종료 상태를 보고할 때: `APP: Sources/WebBrowser/CEF/VJDeckCEFVideoExport.mm:491-540`
- 재생 중인데 새 프레임이 오지 않을 때(watchdog): `VJDeckCEFVideoExport.mm:559-607`
  - A1의 알려진 한계인 `display:none`이 이 경로로 들어갑니다(A1 문서 11절).

이 경로를 받치는 코드가 많습니다. handoff 게이트, Recover 모드, 미러 억제, 감마 맞춤 셰이더, CORS 프록시가 그것입니다. PR #212 리뷰에서 고친 문제도 상당 부분이 두 경로를 오가는 순서에서 나왔습니다.

질문은 네 가지입니다.

1. 숨김 영상이 왜 멈추는가, 가장 작은 엔진 수정은 무엇인가
2. iframe 영상은 어떻게 하는가
3. 그 밖의 폴백 사유는 무엇이고, 미러 없이 각각 어떻게 처리하는가
4. 앱에서 무엇을 지우고 무엇을 남기는가

## 2. 숨김 영상 (질문 1)

### 2.1 `display:none`에서 멈추는 정확한 경로

1. **페인트가 없으면 video 레이어가 빠집니다.**
   - video의 cc 레이어(`SurfaceLayer`)는 `VideoPainter`가 foreign layer로 기록할 때만 레이어 트리에 들어갑니다. `C: third_party/blink/renderer/core/paint/video_painter.cc:97-110`
   - `display:none`이면 `LayoutVideo` 자체가 없으니 이 기록도 없습니다.
   - `PaintArtifactCompositor`는 기록된 foreign layer만으로 자식 목록을 다시 만듭니다. `C: third_party/blink/renderer/platform/graphics/compositing/paint_artifact_compositor.cc:1343`
   - 목록에서 빠진 레이어는 부모에서 떨어지며 `SetLayerTreeHost(nullptr)`를 받습니다. `C: cc/layers/layer.cc:313-320, 460`
2. **레이어가 빠지면 surface 참조도 빠집니다.**
   - `SurfaceLayer::SetLayerTreeHost`는 제출 상태 콜백을 `false`로 부르고, `RemoveSurfaceRange`로 페이지의 참조 목록에서 video surface를 뺍니다. `C: cc/layers/surface_layer.cc:159-182`
   - LTH의 surface range는 compositor frame의 `referenced_surfaces`가 됩니다. `C: cc/trees/layer_tree_host.cc:1924-1930`, `C: cc/trees/layer_tree_host_impl.cc:2706-2710`
3. **참조가 없으면 집계되지 않습니다.**
   - viz는 그려진 surface와, 그것이 참조하지만 그리지 않은 surface까지만 prewalk합니다. 그리지 않은 surface도 재귀로 따라갑니다. `C: components/viz/service/display/surface_aggregator.cc:2068-2081`
   - 참조가 끊긴 video surface는 이 집합에 없습니다. 그래서 aggregated damage 알림(`surface_aggregator.cc:2045-2048`)도, 캡처 요청 실행(`surface_aggregator.cc:2100-2106`)도 일어나지 않습니다.
   - `FrameSinkVideoCapturer`는 damage가 와야 캡처하므로 프레임이 끊깁니다.
4. **force-submit만으로는 못 살립니다.**
   - A1의 force-submit은 `ShouldSubmit()`를 참으로 만들어 submitter가 계속 제출하게 합니다. `C: third_party/blink/renderer/platform/graphics/video_frame_submitter.cc:916-919`
   - 하지만 그 프레임은 모두 그리지 않은 프레임입니다. force-submit이면 `may_throttle_if_undrawn_frames`가 켜집니다(`video_frame_submitter.cc:984`). 그래서 그리지 않은 프레임이 3장을 넘으면 viz가 BeginFrame을 1초에 1번으로 줄입니다. `C: components/viz/service/frame_sinks/compositor_frame_sink_support.cc:1546-1553`
   - 그러면 VideoFrameCompositor는 250 ms 배경 렌더로 넘어갑니다. `C: third_party/blink/renderer/platform/media/video_frame_compositor.cc:28, 426`
   - 이전 실측에서 `display:none` 영상의 rVFC가 약 4 Hz였던 것이 이 때문입니다. 지금 앱이 이때 넘어가는 미러도 rVFC로 blit하므로 약 4 Hz입니다.

### 2.2 숨김 방식별 판정

| 경우 | 소스상 원인 | A1 | 패치 후(실측) |
|---|---|---|---|
| `display:none` | LayoutObject 없음 → 페인트 없음(2.1) | 멈춤 | 60/s |
| `visibility:hidden` | `ReplacedPainter::ShouldPaint`가 `visibility != visible`이면 그리지 않음. `C: third_party/blink/renderer/core/paint/replaced_painter.cc:407-413` | 멈춤 | 60/s |
| 0×0 | 빈 rect는 cull rect와 겹치지 않아 그리지 않음. `replaced_painter.cc:415-418`, `C: third_party/blink/renderer/platform/graphics/paint/cull_rect.cc:126-130` | 멈춤 | 60/s |
| `content-visibility:hidden` 조상 | 하위 트리 페인트를 건너뜀. `ContentVisibilityMediaPlayback`은 experimental이라 일시정지는 없음. `C: third_party/blink/renderer/platform/runtime_enabled_features.json5:1629-1631`, `C: third_party/blink/renderer/core/html/media/html_media_element.cc:3622-3625` | 멈춤 | 60/s |
| cull rect 밖(아주 먼 곳) | 그리지 않음. `replaced_painter.cc:415-418`. cull rect는 뷰포트보다 넓게 잡혀서 보통의 화면 밖 스크롤은 여전히 그려집니다. `cull_rect.cc:64-69` | 멈춤(소스상 예측) | 60/s(30000px 스크롤) |
| `opacity:0` | 그리고 레이어도 남음. opacity 0은 paint timing만 무시합니다. `C: third_party/blink/renderer/core/paint/paint_layer_painter.cc:342-344` | 됨 | 됨(측정 안 함) |
| iframe 요소 `display:none` (same-origin) | 자식 문서가 통째로 그려지지 않음 | 멈춤 | 60/s |
| 문서에서 떼어 냄 | 표준대로 떼어 내면 일시정지됩니다. `html_media_element.cc:979-982, 5271-5283`. 떼어 낸 요소로 시작하거나 `Retarget`하면 `INVALID_TARGET`입니다. `CEF: libcef/renderer/frame_impl.cc:1126` | — | 이미 export 중이면 force-submit과 keep-alive가 `Stop`이나 `Retarget`까지 남습니다. 연결 여부는 시작과 `Retarget` 때만 봅니다. 정책: 요소가 사라지면 `Retarget`이나 `Stop`을 부르는 것은 앱 책임입니다(공개 헤더에 적음). tracker는 연결된 다른 요소로 `Retarget`하거나 `Stop`합니다. 페이지가 다시 붙여 재생하면 계속 나올 것으로 봅니다(측정 안 함). |

### 2.3 고친 방법: video surface를 페이지에 계속 붙여 두기

`cc::ScopedKeepSurfaceAlive`는 LTH에 `(id, id)` range를 더하고, 소멸할 때 뺍니다. `C: cc/trees/layer_tree_host.cc:669-685`, `C: cc/trees/layer_tree_host.h:137-146, 317`

- Chromium 브라우저 쪽 `ui::Compositor`가 캡처 중 surface를 살려 두는 데 이미 쓰는 공개 cc 클래스입니다. `C: ui/compositor/compositor.cc:1099-1110`
- 레이어가 빠져도 이 참조는 남습니다. 그래서 viz는 video surface를 "그리지 않은 참조 surface"로 prewalk하고, 캡처러의 복사 요청을 `CopyUndrawnSurfaces`로 실행합니다.
- 복사한 프레임은 drawn으로 표시되므로(`surface_aggregator.cc:1508-1512`) 2.1의 throttle에도 걸리지 않습니다. A1에서 화면 밖 스크롤이 캡처되는 것과 같은 경로입니다(A1 문서 2.2, 2.5).

**Chromium 패치**(새 파일 `vjdeck_video_export_hidden.patch`. A1의 `vjdeck_video_export.patch`는 그대로 두고 그 위에 적용합니다):

1. `WebMediaPlayer::SetSurfaceKeepAliveForExternalCapture(SurfaceKeepAliveCallback)`
   - 콜백은 `SurfaceId`를 받아 `std::unique_ptr<cc::ScopedKeepSurfaceAlive>`를 돌려줍니다.
   - 플레이어는 콜백이 있는 동안 SurfaceId가 바뀔 때마다 이 콜백으로 참조를 새로 받고 이전 참조를 버립니다. 바뀌는 시점은 첫 프레임과 해상도 변경입니다. `OnSurfaceIdUpdated`이고, 크기가 바뀌면 `GenerateNewSurfaceId`가 불립니다(`video_frame_submitter.cc:813-817, 1004-1012`).
   - 새 참조를 먼저 더하고 이전 참조를 지우므로 빈 구간이 없습니다.
2. WMPI에 구현합니다. `OnSurfaceIdUpdated` 앞머리에서 갱신합니다. `C: third_party/blink/renderer/platform/media/web_media_player_impl.cc` (A1 기준 779행)
3. `WebMediaPlayerMS`(MediaStream, WebRTC나 getUserMedia 영상)에 force-submit과 keep-alive를 함께 넣었습니다. A1은 WMPMS에 force-submit이 없어서 이런 영상은 화면 밖에 나가면 멈췄습니다.
   - PiP용 force-submit과 OR로 합치는 지점은 WMPI와 같습니다. `ActivateSurfaceLayerForVideo`, `OnDisplayTypeChanged`가 그 지점입니다.

**CEF 패치**(`0002`):

- `blink_glue::SetVideoSurfaceKeepAlive(element, keep)`가 플레이어에 콜백을 넘깁니다. `CEF: libcef/renderer/blink_glue.cc:210-249`
  - 콜백은 실행되는 시점에 요소가 속한 프레임에서 local root 위젯을 찾아, 그 LTH로 keep-alive를 만듭니다. 요소는 `WeakPersistent`로만 잡습니다.
- 렌더러 프로세스 하나에 등록부(`VideoExportRegistry`) 하나를 두고, force-submit과 같은 조건으로 이것을 켜고 끕니다. `CEF: libcef/renderer/frame_impl.cc:83-203`
  - force-submit과 keep-alive는 플레이어 하나에 걸리는 설정입니다. 그런데 같은 플레이어를 여러 `CefFrame`이 export할 수 있습니다. same-origin iframe의 영상을 iframe 자신의 `CefFrame`과 부모 `CefFrame`이 함께 export하는 경우입니다. 그래서 등록 정보를 프레임마다 두지 않고 프로세스에 하나만 둡니다.
  - 키는 브라우저의 `export_id`입니다. 브라우저 프로세스 전체에서 하나씩 늘리는 값이라 프레임끼리 겹치지 않습니다. 항목은 export한 프레임(`owner`), 프레임 싱크, 요소, `keep_submitting_when_offscreen`을 담습니다.
  - 시작, `Retarget`, 해제(`Stop`), 연결 끊김은 모두 등록부를 거칩니다. 끝나는 항목을 지운 뒤 남은 항목을 보고 플레이어 설정을 다시 정합니다. 조건은 그 프레임 싱크에 `keep_submitting_when_offscreen`인 항목이 어느 프레임에서든 하나라도 남은 것입니다. 마지막 항목이 사라질 때만 풀립니다.
  - 프레임이 분리되면 그 프레임의 항목만 지우고 플레이어는 건드리지 않습니다. 그 문서와 플레이어가 함께 사라지기 때문입니다. 다른 프레임의 항목은 남습니다.
  - export가 없으면 아무것도 바뀌지 않습니다. 같은 프레임 안의 이중 export도 전과 같이 동작합니다.
  - 새 플레이어(새 미디어)로 바뀌면 이전 플레이어는 참조와 함께 사라집니다. 새 플레이어는 앱의 `Retarget` 때 다시 켜집니다.
- 공개 API는 그대로입니다. `keep_submitting_when_offscreen`, `INVALID_TARGET`, `StartVideoExport`, `CefVideoExport::Retarget`의 주석만 고쳤습니다.
  - CEF API 해시는 `//` 주석을 지우고 계산하므로(`CEF: tools/cef_api_hash.py:39, 170`) 해시가 바뀌지 않습니다. 기존 앱 바이너리와 호환됩니다(9절 실험도 A1용으로 빌드한 앱 그대로였습니다). 리뷰 반영 뒤에도 `cef_api_hash.py`와 `version_manager.py -u --fast-check`로 해시가 같음을 확인했습니다(9.1절).

### 2.4 검토하고 버린 대안

1. **페인트 단계에서 레이어를 남기기**(`VideoPainter`나 `PaintArtifactCompositor` 수정): `display:none`에는 LayoutObject가 없어 걸 곳이 없습니다. 페인트와 레이어화 규칙을 건드리므로 영향 범위가 큽니다.
2. **viz에서 surface 고정**(캡처러가 대상 surface를 직접 집계하게): `FrameSinkManager`, `SurfaceAggregator`, Display 스케줄링을 바꿔야 합니다. damage를 만들어 줄 Display가 없다는 문제도 따로 풀어야 합니다.
3. **LocalSurfaceId range를 꾸며 넣기**: 크기가 바뀔 때마다 id가 바뀌므로 결국 갱신 로직이 필요합니다. cc 내부 규칙에 기댑니다.

`ScopedKeepSurfaceAlive`는 cc가 이 용도로 이미 제공하는 장치이고, 갱신 지점도 `OnSurfaceIdUpdated` 하나입니다.

### 2.5 부작용

- **전력**: export 중인 숨긴 영상이 보이는 영상과 같은 비용(60 Hz 복사)을 냅니다. 지금은 숨기면 미러가 약 4 Hz로 그렸습니다. 늘어나는 비용은 덱이 그 영상을 원할 때만 생깁니다. A1의 `SetDemand`가 그 조건이고, 탭이 덱에 연결됐거나 선택됐거나 미리보기가 열렸을 때입니다. export가 없으면 아무것도 바뀌지 않습니다.
- **사이트가 볼 수 있는 변화**: export 중인 숨긴 영상의 `requestVideoFrameCallback`이 약 4 Hz 대신 화면 주기로 불립니다. 레이아웃, IntersectionObserver, `visibilityState`, 재생 상태는 바뀌지 않습니다.
- **메모리**: video surface 하나를 더 오래 살려 둘 뿐입니다. 어차피 있는 surface입니다.
- **페이지 compositor**: 참조 목록에 range가 하나 늘어 첫 갱신 때 commit이 한 번 더 일어납니다. 매 프레임 비용은 viz의 undrawn prewalk 한 번입니다.

### 2.6 릴리스마다 리베이스 부담

- **두 Chromium 패치의 경계**: CEF patcher는 패치마다 따로 "역적용되면 이미 적용됨, 아니면 정방향 적용"을 판정합니다(`CEF: tools/git_util.py:182-196`). 그래서 `vjdeck_video_export_hidden.patch`는 A1 hunk의 바뀐 줄과 앞뒤 문맥 3줄을 건드리면 안 됩니다. 건드리면 두 패치를 모두 적용한 트리에서 A1의 역적용 검사가 실패해 빌드가 멈춥니다.
  - 그래서 keep-alive 선언과 정의를 A1 hunk에서 떨어진 곳에 둡니다. `web_media_player.h`는 `GetSrcAfterRedirects` 다음, WMPI 헤더는 `GetVideoFramePresentationMetadata` 다음과 `embedded_media_experience_enabled_` 다음, WMPI 소스는 `GetVideoFramePresentationMetadata` 정의 다음입니다.
  - 리베이스 때 두 패치를 다시 만들면 같은 조건을 지킵니다. 확인 방법: 깨끗한 트리, A1만 적용, 둘 다 적용의 세 상태에서 각 패치의 `git apply -p0 --ignore-whitespace --reverse --check`와 `--check`가 CEF patcher와 같은 결론을 내는지 봅니다.
- `web_media_player.h`: `GetSurfaceId` 옆에 가상 메서드 하나(A1), `GetSrcAfterRedirects` 다음에 하나(후속)를 더합니다. 충돌 가능성은 낮습니다.
- WMPI 4곳, WMPMS 5곳: `OnSurfaceIdUpdated`, `OnDisplayTypeChanged`, `ActivateSurfaceLayerForVideo`, `GetSurfaceId` 근처입니다. PiP 쪽 리팩터링이 있으면 충돌합니다. 그래도 문맥이 분명해서 손으로 옮기기 쉽습니다.
- `0002`의 의존: `cc::LayerTreeHost::CreateScopedKeepSurfaceAlive`(`ui::Compositor`도 쓰는 API)와 `WebFrameWidgetImpl::LayerTreeHostForTesting()`. 뒤의 것은 이름만 테스트용이고 공개 메서드입니다(`C: third_party/blink/renderer/core/frame/web_frame_widget_impl.h:705`). 걱정되면 Chromium 패치에 테스트용이 아닌 접근자를 5줄로 더할 수 있습니다.
- 예상: 마일스톤마다 대부분 그대로 적용되고, 충돌이 나도 10–30분입니다.

## 3. iframe 영상 (질문 2)

### 3.1 same-origin iframe

전제: tracker는 이미 same-origin iframe의 영상을 후보로 모읍니다(`APP: .../WebBrowserVideoTracker+Core.js:89`). export 대상으로만 거릅니다(`Output.js:87`).

| | (가) 앱이 자식 `CefFrame`을 찾아 그 프레임에서 export | (나) CEF 검사를 자손 프레임까지 넓힘 |
|---|---|---|
| CEF | 그대로 | `frame_impl.cc` 검사 1곳 +20줄 |
| 앱 | tracker가 자식 프레임 식별자를 보고, 네이티브가 `CefFrame`을 찾아 export를 프레임별로 관리. 콘솔 메시지에는 프레임이 없어(`CEF: include/cef_display_handler.h:116-120`) 식별자를 따로 만들어야 합니다. 프레임 교체와 탐색 처리도 필요합니다. | `ownerDocument === document` 조건 삭제 1줄 |
| 대상 표현식 | 자식 프레임의 전역 변수 | 지금처럼 main frame의 `window.__vjdeckExportTarget` |
| 수명 | 자식 프레임 탐색마다 `FRAME_GONE` → 재시작 | 요소 기준. 자식 프레임이 바뀌면 tracker의 새 token → `Retarget` |

**권장: (나).**

- 검사는 `!IsSameOrDescendantFrame(element frame, frame)`입니다. 요소 프레임에서 `WebFrame::Parent()`를 따라 올라가 `frame`을 만나면 통과합니다. `CEF: libcef/renderer/frame_impl.cc:1066-1077, 1126-1133`
- 허용 범위는 "식이 DOM에 접근할 수 있는 같은 프로세스 자손 프레임"입니다. 엄격한 same-origin 검사가 아닙니다. 예를 들어 `document.domain`으로 출처를 완화한 자손 프레임도 식이 요소를 돌려주면 통과합니다. 보통은 same-origin iframe입니다. 공개 헤더도 이렇게 적었습니다.
- 같은 출처의 팝업이나 opener의 영상은 다른 브라우저에 속하므로 여전히 `INVALID_TARGET`입니다. A1이 원래 막으려던 경우가 이것입니다.
- 브라우저 쪽 검증은 바꾸지 않습니다. 싱크의 client id가 main frame 위젯의 client id(렌더러 프로세스마다 하나)와 같은지 봅니다. `0001` 패치 1020–1037행
  - 같은 프로세스의 자손 프레임이면 그대로 통과합니다.
- 같은 영상을 부모와 자식 `CefFrame`이 함께 export해도 서로의 설정을 끄지 않습니다. 플레이어 설정은 프로세스 등록부가 정합니다(2.3). 앱은 main frame에서만 export하므로 지금 앱에서는 생기지 않는 경우입니다.
- keep-alive는 요소 프레임의 local root LTH에 겁니다. same-origin iframe이면 main frame과 같은 LTH입니다. 그래서 iframe 요소를 숨겨도 계속 나옵니다(9절 실측 3).
- 드문 경우가 하나 있습니다. cross-origin iframe 아래에 다시 main과 같은 출처의 손자 프레임이 있을 때입니다. 그 손자는 자기 local root를 가집니다. 중간의 OOPIF가 숨겨지면 멈출 수 있습니다(측정 안 함, 7절 위험 6).

### 3.2 cross-origin iframe(OOPIF): 필요한 일과 비용

지금은 export와 미러 **둘 다 안 됩니다**. tracker는 main frame에만 주입되고(`APP: Sources/WebBrowser/CEF/VJDeckCEFTabController.mm:337-354`) 다른 출처의 DOM에 닿지 못합니다. 따라서 미러 제거와는 무관합니다.

지원하려면 다음이 필요합니다.

1. 모든 프레임에 tracker 주입: `OnLoadEnd`가 프레임마다 오므로 주입 자체는 쉽습니다.
2. 프레임 식별: 콘솔 메시지 채널에 프레임 정보가 없으니 `CefProcessMessage`나 프레임 식별자를 실은 보고 형식이 필요합니다.
3. 후보 취합: 프레임별 후보를 네이티브에서 합쳐 하나를 고르고, 소스 선택기, 재생 제어, 포커스, 오디오 처리를 그 프레임으로 보내야 합니다. 지금 tracker는 이것을 한 문서 안에서 다 처리합니다.
4. export: OOPIF의 `CefFrame`으로 `StartVideoExport`를 부르면 됩니다. 브라우저 쪽 검증은 `rfh->GetRenderWidgetHost()`를 쓰고, 이것은 그 프레임의 local root 위젯입니다(`C: content/browser/renderer_host/render_frame_host_impl.cc:6995-7001`). 그래서 엔진 변경 없이 될 것으로 봅니다(측정 안 함).
   - OOPIF가 숨겨지면 그 위젯 surface 자체가 참조에서 빠집니다. 2.3의 방식을 부모 쪽까지 넓혀야 할 수 있습니다.
5. 비용 추정: 앱 약 600–1000줄, 3–5일, 엔진 0–1일입니다. 사용 빈도를 보고 따로 정할 일입니다.

## 4. 남는 폴백 사유 전체 (질문 3)

### 4.1 사유별 처리

"지금"은 PR #212 앱의 동작입니다. "바꾼 뒤"는 미러를 지운 뒤의 동작입니다.

| # | 경우 | 지금 | 바꾼 뒤 | 미러는 그릴 수 있었나 |
|---|---|---|---|---|
| 1 | 숨김 5종(2.2) | watchdog → 미러(`display:none`에서 약 4 Hz) | **엔진 수정**(2.3)으로 export 계속 | 약 4 Hz로만 |
| 2 | same-origin iframe 영상 | tracker가 거름 → 미러 | **엔진 수정**(3.1) + tracker 1줄 | 예 |
| 3 | OOPIF 영상 | tracker가 못 봄 → 둘 다 안 됨 | 그대로(**허용하는 공백**, 3.2) | 아니오 |
| 4 | Canvas 모드 | 미러 | 미러 그대로 | 예 |
| 5 | `NO_SURFACE`(메타데이터 전) | 미러 + 0.3 s 간격 재시도 20회 | **재시도** 그대로, 덱은 **마지막 프레임 유지**. 이후 `loadedmetadata`의 새 token이 다시 지정 | 아니오(그릴 프레임이 아직 없음) |
| 6 | `NOT_A_VIDEO`, `INVALID_TARGET`(탐색 경합, 떼어 낸 요소) | 위와 같음 | 위와 같음. tracker가 다른 요소를 고르면 새 token | 떼어 낸 요소는 일시정지 상태 |
| 7 | `FRAME_GONE`(탐색, 렌더러 종료) | 0.5 s 뒤 재시작 3회 후 포기 → 이 문서는 미러 | **재시작**(백오프 0.5→1→2→5 s, 포기 없음), **마지막 프레임 유지** | 새 문서에서 미러도 처음부터 |
| 8 | `CAPTURE_FAILED`(GPU 프로세스 손실, GPU 합성 없음, 버퍼 할당 실패) | 위와 같음 | 위와 같음 | GPU 손실이면 WebGL도 끊김 |
| 9 | watchdog 정지(재생 중인데 새 프레임 없음) | refresh → 미러 | 알려진 원인(1, 2)은 사라졌습니다. 알 수 없는 원인에 대비해 **작은 정지 감시만 남겨 export를 재시작**합니다. 미러 handoff는 두지 않습니다. 로그로 남겨 현장에서 찾습니다. | — |
| 10 | 숨긴 채 새 미디어(`src` 교체) | 미러가 잠깐 덮음 | `loadedmetadata` → 새 token → `Retarget`. 그 사이에는 **마지막 프레임 유지**. 하네스에서 1초 늦게 `Retarget`했을 때 약 1초 공백이 있었습니다(9절 실측 3). 실제 tracker는 `loadedmetadata`에서 바로 합니다. | 예 |
| 11 | `StartVideoExport`가 null 반환 | 덱이 멈춘 채 남음(버그) | **재시도**(7과 같은 백오프) | — |
| 12 | A/B 스위치 끔(`webBrowserVideoExport`) | 미러 | **스위치 삭제** | — |
| 13 | `__vjdeckVideoExportFailed`(포기) | 그 문서는 계속 미러 | **삭제** | — |
| 14 | CORS로 불투명한 영상 | export는 영향 없음. 미러는 CORS 프록시로 다시 불러옴 | export만. **CORS 프록시 삭제** | 프록시가 있어야만 |
| 15 | MediaStream 영상이 숨거나 화면 밖 | A1은 WMPMS force-submit이 없어 멈춤 → watchdog → 미러 | **엔진 수정**(WMPMS에 force-submit과 keep-alive). 컴파일은 했고 실측은 안 함(7절 위험 8) | 예 |
| 16 | 탭이 필요 없음(덱 미연결) | export 중지 | 그대로 | — |

덱이 "마지막 프레임 유지"를 하는 것은 지금도 경로를 바꾸는 순간의 규칙입니다(`VJDeckCEFVideoExport.h:24-30`). 새로 만들 것은 없습니다.

### 4.2 미러도 못 그리는 경우

- **OOPIF 영상**: tracker가 닿지 못합니다(3.2).
- **EME**: 두 경로 모두 실측하지 않았습니다.
  - 빌드에 `enable_widevine=true`가 있습니다(`out/Dev_GN_arm64/args.gn`). 하지만 앱이 VMP 서명을 받지 않아 대부분의 Widevine 라이선스 서버가 거절할 것입니다. 이 경우 재생 자체가 안 됩니다.
  - Clear Key나 소프트웨어 Widevine 프레임은 둘 다 될 수도 있습니다. 보호 콘텐츠의 복사 요청이나 `texImage2D`가 막히면 둘 다 안 됩니다.
  - 미러가 export보다 나을 근거는 없으므로 제거의 걸림돌이 아닙니다. 개발 빌드에서 Clear Key 테스트 페이지로 확인할 항목에 넣습니다(8절).
- **`<video>` 없이 그리는 플레이어**(WebCodecs + canvas 등): `<video>`가 아니라 Canvas 모드 대상입니다. 이번 변경과 무관합니다.
- **소리만 있는 미디어를 `<video>`로 재생**: 프레임이 없으니 둘 다 보여 줄 것이 없습니다.
- **GPU 합성이 없는 환경**: export는 `CAPTURE_FAILED`입니다. WebGL 미러도 소프트웨어로 떨어져 사실상 쓸 수 없습니다.

## 5. 앱 쪽 제거 계획 (질문 4)

줄 수는 PR #212(`2cf01f13`)를 기준으로 셌습니다.

### 5.1 지우는 것

| 대상 | 위치 | 줄 수(대략) |
|---|---|---|
| CORS 프록시 | `Sources/WebBrowser/CEF/VJDeckCEFCORSMediaProxy.mm` 전체, `VJDeckCEFTabController.mm`·`VJDeckCEFInternal.h`의 연결부 | 482 + 약 30 |
| tracker CORS 재로딩 | `WebBrowserVideoTracker+CORS.js` 전체, `Output.js`의 `requestCORSUpgrade` 호출 | 162 + 약 5 |
| handoff 게이트 | `VJDeckCEFVideoExportGate.h` 전체 | 46 |
| watchdog, Recover 모드, handoff, 미러 억제, 포기 | `VJDeckCEFVideoExport.mm` 183–372 중 약 60, 380–426 중 약 20, 491–540 중 약 15, 559–650 중 약 85 | 약 180 |
| A/B 스위치 | `VJDeckCEFVideoExport.mm:11, 16, 108-114, 138-177`, `.h:49-59`, `VJDeckCEFRuntime.mm:340-342`, `VJDeckCEFTabController.mm:352, 583`과 `SetVideoExportEnabledForAllTabs` | 약 70 |
| 헤더 설명과 선언 | `VJDeckCEFVideoExport.h`(미러 상호작용 설명 24–41행 등) | 약 40 |
| 미러 억제 | `VJDeckCEFMirrorClient.h:32-47, 100`, `.mm:124` | 약 20 |
| tracker의 export↔미러 연동 | `Output.js`: `exportStreaming`, `__vjdeckExportStreaming`, `__vjdeckSetVideoExport`, `__vjdeckVideoExportFailed`, `exportDelivers`, `corsBlockedForReport`, `closeMirrorOnly` 호출 | 약 60 |
| video 감마 셰이더 | `Output.js:209-230, 237-238, 275-280`(`uVideoTransfer`) | 약 20 |
| video blit | `Output.js:315-320, 336-339, 359-363`, `Playback.js:130, 218` 부근, `CORS.js:61` | 약 25 |
| 보고 필드 | `Report.js`의 export/CORS 관련 갈래, `advancing` 보고(정지 감시를 엔진 프레임 수로 바꾸면 불필요) | 약 20 |
| 테스트 | `WebBrowserDeckTests.swift`: `testMirrorAppliesVideoTransferOnlyToVideos`(982), `testExportTrackerReportsCORSOfPathInUseAndAdvancing`(1005), `testSourcePickerDoesNotLockActiveVideoWhileExportDelivers`(1102), `testVideoExportFrameActions`(1130)<br>`WebBrowserDeckTests+CanvasFocusHold.swift`: CORS 재로딩 테스트 3개(456–565) | 약 220 |
| 합계 | | **약 1,400** |

### 5.2 남기는 것

- **Canvas 모드 미러 전체**: `__vjdeck_mirror` 팝업, `VJDeckMirrorClient`(억제 기능만 뺌), `ensureMirrorGL`/`blitElement`(canvas 전용), `ensureCanvasLoop`의 canvas 갈래
- **rVFC 체인**(`Output.js:327-343`): blit은 빠집니다. `enforcePlaybackRange`와 `noteActiveFrameReady`(재생 범위, 프레임 준비 표시)에 필요합니다.
- **PreviewAtlas**: 소스 선택기 미리보기입니다. cross-origin 영상 타일은 지금도 export 모드에서 비어 있습니다. CORS 업그레이드 요청은 미러 blit에서만 나가기 때문입니다(`Output.js:291`). 프록시를 지우면 이 상태가 그대로 굳습니다. 미리보기 타일까지 엔진에서 받으려면 따로 작업해야 합니다.
- **`corsBlocked` UI**: Canvas 모드의 오염된 canvas(SecurityError)와 미리보기 타일에 여전히 씁니다.
- **export 본체**: 대상 지정, token, `Retarget`, `RequestRefresh`(일시정지 중 탐색), `SetDemand`, lease, 통계

### 5.3 새로 쓰는 것(약 200줄)

- `setExportTarget`의 iframe 조건 삭제. iframe 영상의 `loadedmetadata`/`seeked` 리스너는 요소에 붙으므로 그대로 동작합니다.
- 상태 처리 단순화: 멈춤 상태는 재시도, 종료 상태는 백오프 재시작(포기 없음), null 반환도 재시도. 모두 마지막 프레임을 유지합니다. 약 40줄.
- 작은 정지 감시: 재생 중인데 정해진 시간(예: 1 s) 동안 새 내용이 없으면 export를 다시 시작하고 로그를 남깁니다. 미러 handoff는 없습니다. 약 40줄.
- tracker: Canvas 모드가 아닐 때는 팝업을 열지 않게 정리. 약 30줄.
- 테스트: iframe 대상 지정, 상태별 재시도와 재시작, 정지 감시 재시작, Canvas 모드 미러 유지. 약 90줄.

### 5.4 A/B 스위치(`webBrowserVideoExport`)

**지우기를 권장합니다.**

- 스위치를 남기면 video 미러 경로(blit, 감마, CORS 프록시)를 함께 남겨야 합니다. 그러면 이번 작업의 의미가 없어집니다.
- 문제가 생겼을 때 돌아갈 길은 이전 릴리스입니다(1.11 계열은 미러 전용).
- 진단용으로는 export 통계 로그(`VJDECK_VIDEO_EXPORT_STATS`)를 남겨 둡니다.

### 5.5 규모 요약

- 삭제 약 1,400줄. CORS 프록시와 CORS.js가 절반을 차지합니다.
- 작성 약 200줄
- 앱 상태 기계가 "export 세션 하나 + 재시도"로 줄어듭니다. PR #212 리뷰 라운드를 차지했던 경로 전환 경쟁 상태가 모두 사라집니다.

## 6. 패치 내용

### Chromium

Chromium 변경은 두 파일입니다. A1 파일은 그대로 두고 후속 변경을 새 파일로 나눴습니다. A1만 적용된 트리를 올릴 때 CEF patcher가 A1은 "이미 적용됨"으로 건너뛰고 새 파일만 적용하게 하려는 것입니다(2.6, 10절).

`patches/chromium/vjdeck_video_export.patch`(A1, 3파일 +34/−2): `SetForceSubmitForExternalCapture`. A1 문서 그대로입니다.

`patches/chromium/vjdeck_video_export_hidden.patch`(후속, 5파일 +107/−2):

| 파일 | 내용 |
|---|---|
| `third_party/blink/public/platform/web_media_player.h` | `SetSurfaceKeepAliveForExternalCapture`와 콜백 타입. `cc::ScopedKeepSurfaceAlive` 전방 선언 |
| `third_party/blink/renderer/platform/media/web_media_player_impl.{h,cc}` | keep-alive 구현. `OnSurfaceIdUpdated`에서 갱신 |
| `third_party/blink/public/web/modules/mediastream/web_media_player_ms.h`, `third_party/blink/renderer/modules/mediastream/web_media_player_ms.cc` | force-submit(PiP와 OR)과 keep-alive |

### CEF(`patches/cef/0002-video-export-hidden-and-iframe.patch`, 8파일 +253/−88)

| 파일 | 내용 |
|---|---|
| `libcef/renderer/blink_glue.{h,cc}` | `SetVideoSurfaceKeepAlive`. 요소의 local root LTH로 keep-alive 생성 |
| `libcef/renderer/frame_impl.{h,cc}` | 자손 프레임 허용(`IsSameOrDescendantFrame`). 프레임별 맵 대신 프로세스 등록부 `VideoExportRegistry`. 플레이어 설정(force-submit, keep-alive)을 모든 프레임의 export를 보고 정함 |
| `patch/patch.cfg` | `vjdeck_video_export_hidden`을 A1 항목 다음에 등록 |
| `include/cef_browser.h`, `include/cef_video_export.h`, `include/internal/cef_types.h` | 주석만(대상 범위, `keep_submitting_when_offscreen`의 의미, 떼어 낸 요소는 `Retarget`/`Stop`까지 설정 유지). C API 헤더 주석은 `scripts/build.sh`의 `version_manager.py -u`가 다시 만듭니다. |

## 7. 위험 요소

1. **`LayerTreeHostForTesting()` 사용**: 동작은 같지만 이름이 테스트용입니다. 다음 리베이스 때 이름이 바뀌면 컴파일 오류로 바로 드러납니다. 대안은 2.6에 적었습니다.
2. **캡처가 연달아 빠질 때의 throttle**: keep-alive가 있어도 캡처가 4번 이상 연달아 빠지면 BeginFrame이 1초에 1번으로 줄어듭니다. 앱이 lease를 오래 붙잡아 풀이 마를 때 일어날 수 있습니다. 다음 캡처가 drawn으로 표시하면 풀립니다. 실측에서는 한 번도 없었습니다(lease 최대 6/11). 보이면 Chromium 패치에서 외부 캡처 중에는 `may_throttle_if_undrawn_frames`를 끄는 5줄을 더합니다.
3. **해상도 변경 순간**: SurfaceId가 바뀌는 그 프레임에 한 장 공백이 생길 수 있습니다. MSE 실측에서는 공백이 없었습니다.
4. **숨긴 채 새 미디어**: `Retarget` 전까지 덱은 마지막 프레임을 유지합니다. 미러가 덮어 주던 짧은 구간이 없어집니다(4.1의 10).
5. **사이트 동작**: export 중인 숨긴 영상의 rVFC 빈도가 올라갑니다(2.5). rVFC 횟수로 무언가를 판단하는 사이트는 드뭅니다.
6. **cross-origin 중간 프레임 아래의 same-origin 손자 프레임**(3.1): 검사는 통과합니다. 그런데 중간 OOPIF가 숨으면 멈출 수 있습니다. 매우 드뭅니다.
7. **미러라는 안전망이 사라짐**: 알 수 없는 원인으로 export가 멈추면 덱이 멈춥니다. 5.3의 정지 감시(재시작 + 로그)로 줄이고 현장 로그로 찾습니다.
8. **실측하지 않은 것**: WMPMS(WebRTC, getUserMedia), EME, GPU 프로세스 강제 종료 후 재시작, BFCache 복귀, 떼어 낸 뒤 다시 재생, `opacity:0`, 부모·자식 `CefFrame`의 같은 영상 이중 export(코드로만 확인, 9.1절). 앞의 셋은 8절 순서에 넣었습니다.
9. **떼어 낸 요소의 설정 유지**(알려진 한계, 정책): 연결 여부는 시작과 `Retarget` 때만 봅니다. 이미 export 중인 요소를 문서에서 떼어 내도 force-submit과 keep-alive는 `Stop`이나 `Retarget`까지 남습니다. 비용은 일시정지된 플레이어 하나의 surface 참조와, 등록부의 요소 참조(강한 GC 참조)가 붙잡는 그 요소의 문서입니다. 부모 프레임이 자식 iframe의 영상을 export하던 중 그 iframe이 다른 문서로 이동하거나 제거되면, 이전 iframe 문서 전체가 같은 `export_id`의 다음 `Retarget`이나 `Stop`까지 메모리에 남습니다. 무한히 쌓이지는 않고, 파괴된 플레이어의 설정이 새 플레이어에 적용되지도 않습니다. 앱 tracker는 요소가 사라지면 `Retarget`하거나 `Stop`하므로 실제로는 길게 남지 않습니다. 공개 헤더(`keep_submitting_when_offscreen`, `Retarget`)에 앱 책임으로 적었습니다.
10. **Document Picture-in-Picture로 옮긴 영상**(알려진 한계, 드묾): Document PiP는 요소를 PiP 창의 문서로 옮기면서 플레이어를 다시 쓸 수 있습니다. keep-alive 콜백은 SurfaceId가 바뀔 때와 CEF가 콜백을 다시 넘길 때(시작, `Retarget`)만 실행됩니다. 그래서 플레이어가 그대로 옮겨지면 keep-alive는 옮기기 전 문서의 local root LTH를 계속 참조하고, 새 문서의 LTH로 옮겨지지 않습니다.
    - 원래 페이지가 살아 있는 동안은 그 페이지가 surface를 참조하므로 캡처가 이어질 것으로 봅니다. 원래 페이지 compositor가 멈추거나 사라지면 숨긴 영상의 캡처가 멈출 수 있습니다(측정 안 함).
    - 해상도 변경이나 `Retarget`이 있으면 그때 새 LTH로 옮겨집니다.
    - VJDeck은 Document PiP를 쓰지 않습니다. 고치려면 Chromium 패치에서 요소의 문서 이동 때(`HTMLMediaElement::DidMoveToNewDocument`) keep-alive를 다시 만들어야 합니다.

## 8. 권장 순서와 예상 시간

1. **이 패치 두 개를 Codex로 리뷰**(정적, 1–2라운드)하고 고친 뒤 개발 빌드 1–2회. 증분 빌드는 약 5–10분입니다. 반나절.
2. **앱 PR**(PR #212 위에 쌓는 후속 PR):
   - 5.3의 iframe 한 줄과 상태 처리부터 넣고 5.1을 지웁니다. 하네스로 2.2의 표와 4.1을 다시 확인합니다.
   - 1–1.5일. Codex 리뷰 라운드를 포함합니다.
3. **남은 실측**: 개발 빌드 framework로 WMPMS(getUserMedia 페이지), EME(Clear Key 테스트 페이지, 두 경로 비교), GPU 프로세스 강제 종료 → `CAPTURE_FAILED` → 재시작을 확인합니다. 반나절.
4. **배포용 빌드 1회**(`scripts/build.sh official`) → Releases 업로드 → fetch-cef 전환 → PR #212와 후속 PR 머지. 빌드는 기계 시간 몇 시간입니다.

- 합계: 사람 작업 약 2.5–3.5일, 개발 빌드 1–2회 더(이번 1회 별도), 배포용 빌드 1회
- PR #212 자체는 지금 상태로 두고 후속 PR에서 미러를 지우기를 권장합니다. #212는 미러가 있는 상태로 리뷰를 마쳤습니다. 두 단계로 나누면 문제가 생겼을 때 어느 쪽인지 가르기 쉽습니다.

## 9. 검증 결과 (2026-12-20, 개발 빌드)

**준비**

- 트리에 두 패치를 적용하고 `autoninja -C out/Dev_GN_arm64 cef:cef_framework`로 증분 빌드했습니다. `scripts/build.sh dev`의 마지막 단계와 같은 빌드이고, 약 5분 걸렸습니다. 컴파일 오류는 0건이었습니다.
- 공개 헤더 주석은 빌드 뒤에 고쳤습니다. 주석만 바뀌었으므로 바이너리와 API 해시에는 영향이 없습니다.
- PR #212 앱 Release 빌드의 격리 사본(`/Volumes/CEFBuild/a1b-test/VJDeck A1b.app`, bundle id `com.bada.VJDeck.a1btest`)에 framework 바이너리만 바꿔 넣었습니다. 앱 재빌드는 없었습니다(API 해시 그대로).
- 앱 실행은 1회(Finder 경유)였고, 같은 실행 안에서 측정 4개를 했습니다.
- coreaudiod는 각 측정 전후와 종료 25초 뒤까지 모두 정상 응답했습니다(`ioproc status 0`, 137–178 ms).

**측정 1. 숨김 5종**(1080p60 프레임 번호 영상, main 문서)

- 각 숨김을 6초씩 유지했습니다(`display:none`, `visibility:hidden`, 0×0, body `content-visibility:hidden`, 30000px 아래로 스크롤).
- 브라우저 창 캡처는 그 구간마다 영상이 사라졌습니다(빈 구간 354–360 vsync, 5회). 정말 숨었다는 뜻입니다.
- 덱(Syphon "VJDeck 1"):
  - 51.1초 동안 3067프레임(60.0/s), 1-step 99.6%
  - 1초 구간마다 진행한 프레임 수 58–61
  - 31 ms를 넘는 간격 2회(32 ms, 그리고 30000px 스크롤 순간 43 ms 1회)
- export 통계는 5초마다 59.2–60.1/s였습니다. 상태 변화, watchdog, 미러 기록은 0건이었습니다.

**측정 2. same-origin iframe 영상**

- 테스트 페이지: main 1080p 영상 + 320×180 same-origin iframe 안의 720p 영상
- 하네스가 `__vjdeckExportTarget`을 iframe 영상으로 바꾸고 token을 올리자, 앱의 `Retarget` 뒤 `STARTED 1280x720`이 왔고 60/s로 들어왔습니다. CEF 검사 완화가 동작한다는 뜻입니다.
- iframe 안 영상을 `display:none`으로 6초: 60/s로 계속 나왔습니다.
- 그 뒤 숨긴 채 `src`를 바꾼 구간은 하네스 한계로 무효입니다. tracker가 그 영상을 감시하지 않아 `Retarget`이 없었고, watchdog이 미러로 넘겼습니다.

**측정 3. iframe 요소 숨김과 숨긴 채 새 미디어**

- iframe 요소 자체를 `display:none`으로 6초: 1280×720으로 60/s 계속
- iframe 안 영상을 숨긴 채 `src`를 1080p로 바꾸고 1초 뒤 `Retarget`(tracker가 `loadedmetadata`에서 하는 일을 흉내 냄): 약 1초 공백 뒤 1920×1080, 60/s 계속. watchdog은 refresh 요청만 남겼고 미러로 넘어가지 않았습니다.

**측정 4. 숨긴 채 같은 플레이어의 해상도 변경**(MSE)

- 720p 10초 + 1080p 10초를 한 SourceBuffer에 넣었습니다. 영상 시간 10.02초의 `resize`가 숨긴 구간 안에 오게 했습니다.
- 덱 프레임 크기가 숨긴 채 1280×720에서 1920×1080으로 바뀌었고, 60/s, 1-step 99.6%였습니다. 31 ms를 넘는 간격은 0회였습니다.
- `OnSurfaceIdUpdated`에서 keep-alive를 갱신하는 경로가 동작한다는 뜻입니다.

### 9.1 리뷰 반영 뒤 확인 (2026-12-20)

Codex 리뷰 1라운드(판정 "수정 후 재리뷰 필요")를 반영한 뒤 다시 빌드하고 앱을 한 번 실행했습니다.

**빌드**

- 실제 트리를 나눈 패치 상태로 맞춘 뒤(10절) `version_manager.py -u --fast-check`와 `tools/patcher.py`를 돌리고 `autoninja -C out/Dev_GN_arm64 cef:cef_framework`로 증분 빌드했습니다.
  - 640초(10분 40초) 걸렸고 오류는 0건이었습니다.
  - Chromium 패치를 나누며 `web_media_player.h`의 선언 위치가 바뀌어 다시 컴파일한 파일이 많았습니다. 같은 시간에 다른 에이전트의 앱 측정이 돌고 있었습니다.
- API 해시는 그대로입니다.
  - `tools/cef_api_hash.py` 결과가 수정 전후 같습니다(mac `a86c62b648e5…`). `dist-a1b`의 `CEF_API_HASH_999999`와도 같습니다.
  - `version_manager.py -u --fast-check`도 "Hashes for experimental version are unchanged"였습니다.

**앱 실행 1회**

- 앱: `/Volumes/CEFBuild/a1b-test/VJDeck A1b.app`(22:49 빌드)를 `/Volumes/CEFBuild/a1c-test/VJDeck A1c.app`(bundle id `com.bada.VJDeck.a1ctest`)로 복사하고 framework 바이너리만 새 빌드로 바꿨습니다.
  - 이 앱은 미러 제거 후속 작업 중인 빌드입니다. tracker가 same-origin iframe의 영상도 export 대상으로 삼습니다.
  - 하네스는 설계 단계의 것을 복사해 포트 47991로 썼습니다. 영상은 이전과 같은 1080p60 프레임 번호 영상입니다.
- Finder로 1회 실행했고, 같은 실행 안에서 측정 2개를 했습니다.

**측정 A. main 문서의 숨김**

- `display:none` 6초, 이어서 `visibility:hidden` 6초
- 덱(Syphon "VJDeck 1"): 24.0초 동안 1440프레임(60.0/s), 1-step 99.7%, 31 ms를 넘는 간격 4회(최대 47.8 ms)
- 브라우저 창 캡처는 숨긴 두 구간에서 각각 360 vsync 동안 비었습니다. 정말 숨었다는 뜻입니다.
- export 통계는 5초마다 59.9–60.2/s였고 상태 변화는 없었습니다.

**측정 B. same-origin iframe**

- 탭을 `if1080.html`(main 문서에는 영상 없음, same-origin iframe 안에 영상)로 옮겼습니다. `FRAME_GONE` → 0.5초 뒤 새 export → `STARTED 1920x1080`이 왔습니다. iframe 영상을 main frame에서 export한 것입니다.
- iframe 안 영상 `display:none` 6초, 이어서 iframe 요소 `display:none` 6초
- 덱: 24.0초 동안 1438프레임(59.8/s), 1-step 99.4%, 31 ms를 넘는 간격 3회(최대 41 ms). 4 이상 건너뛴 것은 측정 시작 첫 프레임 1회뿐입니다.
- 브라우저 창은 두 구간 모두 비었습니다(360, 359 vsync). export 통계는 59.8–60.1/s였습니다.

**종료와 Core Audio**

- 영상 일시정지 → 15초 대기 → 메뉴로 종료했습니다.
- coreaudiod는 실행 전, 실행 직후, 종료 직전, 종료 직후, 종료 20초 뒤 모두 정상이었습니다(`ioproc status 0`, 144–156 ms). 크래시 보고서는 없었습니다.

**코드로만 확인한 것**

- 부모·자식 `CefFrame`의 같은 영상 이중 export(리뷰 1번)는 앱으로 재현할 수 없습니다. 앱은 main frame에서만 export합니다. 코드에서 확인한 순서는 다음과 같습니다.
  - 부모 export → 자식 export → 자식 `Stop`: 자식 항목만 지워집니다. 부모의 `keep_submitting_when_offscreen` 항목이 남아 있어 force-submit과 keep-alive가 유지됩니다.
  - 자식이 `keep_submitting_when_offscreen=false`로 시작하거나 다른 요소로 `Retarget`해도 같습니다. 플레이어 설정은 모든 프레임의 항목을 보고 정합니다.
  - 자식 프레임이 분리되거나 연결이 끊기면 그 프레임의 항목만 지웁니다.

## 10. 트리 상태와 되돌리는 방법

- 실험 변경은 **트리에 남겨 두었습니다.** 리뷰 반영 뒤 트리를 이 저장소 HEAD의 패치와 정확히 같게 다시 맞췄습니다.
  - `src/cef`: `0001` + `0002` 적용. `cef/patch/patches/`에 `vjdeck_video_export.patch`(A1)와 `vjdeck_video_export_hidden.patch` 사본
  - Chromium: CEF patcher가 두 패치를 차례로 적용한 상태(121개 중 2개 적용, 119개 건너뜀). 다섯 파일이 패치 결과와 바이트 단위로 같음을 확인했습니다.
  - `out/Dev_GN_arm64`도 이 상태로 빌드돼 있습니다(9.1절).
  - `scripts/apply-patches.sh`를 다시 돌리면 두 단계 모두 "이미 적용됨"으로 건너뜁니다.

### `scripts/apply-patches.sh`의 판정

- **단계**: CEF 패치 하나와, 그 패치가 `patch.cfg`에 등록하는 Chromium 패치 사본을 한 단계로 묶습니다. 등록은 CEF 패치의 `patch/patch.cfg` hunk에서 더한 `'name'` 줄로 찾습니다. Chromium 패치마다 등록하는 CEF 패치가 정확히 하나여야 합니다.
- **판정**: 작업 트리를 임시 인덱스(`GIT_INDEX_FILE`)로 읽습니다. 추적 파일, CEF 패치가 만드는 파일, Chromium 패치 사본만 읽고 관계없는 추적 안 된 파일은 뺍니다. 그 인덱스에서 마지막 단계부터 되돌립니다.
  - 사본은 이 저장소의 파일과 내용이 같을 때만 지웁니다. CEF 패치는 `git apply --cached --reverse`로 되돌립니다.
  - 앞의 k단계를 되돌린 결과가 HEAD의 tree와 같으면 "앞의 k단계가 적용된 상태"로 봅니다.
  - k가 전체면 "모두 적용됨"으로 끝냅니다.
  - 0 < k < 전체(예: A1만)면 나머지 단계만 적용합니다. 먼저 임시 인덱스에서 적용해 보고, 실패하면 트리를 건드리지 않습니다.
  - 어떤 k도 맞지 않으면 성공 메시지 없이 실패하고(exit 1) 아무것도 바꾸지 않습니다.
  - 적용한 뒤 같은 판정으로 "모두 적용됨"을 다시 확인합니다.
- **사본 검증**: `src/cef`를 `git clone --shared`로 복제한 사본에서 확인했습니다. 실제 트리는 건드리지 않았습니다.

| 상태 | 결과 |
|---|---|
| 깨끗한 트리 | 두 단계 적용. 결과가 기대한 트리와 같음. 다시 돌리면 둘 다 건너뛰고 트리 그대로 |
| A1만(`fddb8f9` 상태: `0001` + A1 사본) | `0001` 건너뜀, `0002`와 hidden 사본만 적용. 결과가 기대한 트리와 같음 |
| 모두 적용 | 둘 다 건너뜀, 트리 그대로 |
| 일부 손상(모두 적용한 뒤 `patch.cfg`만 원복) | 실패(exit 1), 트리 그대로 |
| 이전 판(`13d362b`: `0001` + 옛 `0002` + 통합 Chromium 사본) | 실패, 트리 그대로 |
| A1 적용, 사본 없음 | 실패, 트리 그대로 |
| 모두 적용, hidden 사본 내용이 다름 | 실패, 트리 그대로 |
| 깨끗한 트리 + 관계없는 추적 안 된 파일 | 두 단계 적용(그 파일은 판정에서 뺌) |

- **Chromium 쪽**: 같은 세 상태(깨끗한 트리, A1만, 둘 다)에서 CEF patcher의 판정(`git apply -p0 --ignore-whitespace`의 역방향, 정방향 검사)을 흉내 내 두 패치를 확인했습니다. 세 상태 모두 "적용" 또는 "이미 적용됨"으로 끝났고, 결과가 기대한 파일과 같았습니다. 실제 트리에서도 `tools/patcher.py`가 실패 없이 끝났습니다.

### 다른 트리를 이 상태로 올리기

- **A1 상태(`fddb8f9`) 트리**: 스크립트와 빌드만 돌리면 됩니다. Chromium 쪽은 CEF patcher가 A1을 "이미 적용됨"으로 건너뛰고 새 패치만 적용합니다.

```sh
R=/Volumes/CEFBuild/vjdeck-cef
"$R/scripts/apply-patches.sh" && "$R/scripts/build.sh" dev cef:cef_framework
```

- **이전 판(`13d362b`, 통합 Chromium 패치) 트리**: 옛 `0002`와 통합 패치를 직접 되돌리고 A1 사본을 돌려놓은 뒤 위와 같이 합니다. 이번에 실제 트리를 이렇게 올렸습니다.

```sh
R=/Volumes/CEFBuild/vjdeck-cef
cd /Volumes/CEFBuild/chromium_git/chromium/src
git -C "$R" show 13d362b:patches/cef/0002-video-export-hidden-and-iframe.patch | git -C cef apply -p0 -R
git -C "$R" show 13d362b:patches/chromium/vjdeck_video_export.patch | git apply -p0 -R
cp "$R/patches/chromium/vjdeck_video_export.patch" cef/patch/patches/
"$R/scripts/apply-patches.sh" && "$R/scripts/build.sh" dev cef:cef_framework
```

### A1 상태로 되돌리기

이 설계를 채택하지 않을 때입니다. A1 파일은 그대로이므로 후속 단계만 되돌리면 됩니다.

```sh
R=/Volumes/CEFBuild/vjdeck-cef
cd /Volumes/CEFBuild/chromium_git/chromium/src
git -C cef apply -p0 -R "$R/patches/cef/0002-video-export-hidden-and-iframe.patch"
rm cef/patch/patches/vjdeck_video_export_hidden.patch
git apply -p0 -R "$R/patches/chromium/vjdeck_video_export_hidden.patch"
```

- `dist-a1`, `dist-a1b`, `dist-stage0`은 건드리지 않았습니다.
