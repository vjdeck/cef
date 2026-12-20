# 웹 `<video>` 프레임을 엔진에서 바로 내보내기 (A1 설계)

- 대상: CEF branch 8195 (CEF 160.1.0, Chromium 160.0.8195.19), macOS arm64
- 작성: 2026-12-20. 처음에는 소스 읽기만으로 정리했습니다.
- 상태: 구현 완료. 두 패치는 고치지 않고 첫 빌드에 컴파일됐고, VJDeck 연동 뒤 실측까지 마쳤습니다(11절).
- 줄 번호는 `/Volumes/CEFBuild/chromium_git/chromium/src`를 기준으로 합니다. 이 트리에는 CEF 패치 120개가 이미 적용돼 있습니다(CEF `2ac1e63c9`).
  - `C:`로 시작하면 Chromium `src/` 기준 경로입니다.
  - `CEF:`로 시작하면 `src/cef/` 기준 경로입니다.
  - `APP:`으로 시작하면 VJDeck 앱 저장소(main) 기준 경로입니다.
- 패치:
  - [`patches/chromium/vjdeck_video_export.patch`](../patches/chromium/vjdeck_video_export.patch): Chromium 쪽 변경
  - [`patches/cef/0001-video-frame-export.patch`](../patches/cef/0001-video-frame-export.patch): CEF 트리 쪽 변경
  - 두 패치 모두 위 트리에 `scripts/apply-patches.sh`로 적용합니다.
- 개정 (모두 2026-12-20)
  - 1차 Codex 리뷰 반영: 컴파일 오류 3건, 수명·재지정 버그, 렌더러 요소 검사, 문서 오류 5건(2.2, 2.4, 2.5, 2.6, 2.7)
  - 2차 Codex 리뷰 반영: 컴파일 오류 1건, 멈춘 렌더러의 콜백이 끝난 내보내기를 붙잡던 문제, BFCache 진입 시 렌더러 기록 정리, 컨텍스트 대기 큐 재진입, 보안 잔여 위험 명시
  - 3차 Codex 리뷰 반영: CEF 프레임 연결이 끊기면 브라우저도 내보내기를 끝냄, 다른 스레드에서 시작한 직후의 `Retarget` 순서, 연결이 끊긴 뒤의 요청은 JS 실행 전에 거름, 필수 인자·종료 절차·캡처 주기 문구
  - 4차 Codex 리뷰 반영: 연결이 끊긴 뒤 종료 작업보다 먼저 실행된 `Retarget`이 재연결 큐에 들어가던 문제, C API로 들어온 빈 표현식, `RequestRefresh` 적용 대상 문구, 재시작 시점 규칙
  - 5차 Codex 리뷰: "컴파일·런타임 검증 단계로 넘어가도 되는 초안" 판정. 재시작 시점 문구 보완, 드문 경우 2건을 한계로 기록. 정적 리뷰는 여기서 끝냄

## 0. 결론

**A1은 소스상으로 막히는 곳이 없습니다.** 게다가 생각보다 작게 됩니다.

1. viz는 루트가 아닌 프레임 싱크도 캡처 대상으로 받습니다. `<video>`의 전용 싱크도 그대로 지정할 수 있습니다.
   캡처러는 CEF OSR이 이미 쓰는 `FrameSinkVideoCapturer`와 같은 것입니다.
   IOSurface 풀, GPU 완료 대기, Done 기반 반환, mojo로 브라우저 프로세스에 IOSurface 넘기기가 모두 기존 코드에 있습니다.
   **viz 패치는 필요 없습니다.**
2. 요소에서 FrameSinkId를 얻는 일은 **CEF 자체 코드만으로** 됩니다. `blink_glue.cc`는 이미 blink 내부로 컴파일되므로 `HTMLVideoElement → WebMediaPlayer::GetSurfaceId()`를 부를 수 있습니다.
   경로는 렌더러 → CEF 내부 mojom → 브라우저입니다.
3. Chromium 패치는 **하나, 3파일, +34/−2줄**입니다. 영상이 화면 밖으로 스크롤돼도 프레임을 계속 제출하게 하는 force-submit 플래그입니다. CEF 패치가 이 메서드를 부르므로 지금 형태로는 함께 적용해야 빌드됩니다. 화면 밖 동작이 필요 없으면 호출부를 빼고 이 패치를 생략할 수 있고, 그때는 영상이 뷰포트 안에 보여야 합니다.
4. 탭 숨김으로 인한 일시정지와 그리기 중단은 공개 API로 막습니다.
   `WebContents::IncrementCapturerCount(stay_hidden=true)`를 쓰면 페이지가 `kHiddenButPainting` 상태가 됩니다. 미디어는 이 상태를 "보임"으로 취급하므로, 페이지 숨김에 따른 일시정지와 트랙 끄기가 일어나지 않습니다. 권한 정책으로 "보이지 않으면 재생 금지"를 건 프레임은 예외입니다(2.5).
5. 출력은 처음엔 **BGRA**로 받습니다. 앱의 텍스처 경로를 바꾸지 않아도 되기 때문입니다. NV12도 가능하지만 limited range BT.709로 나옵니다. 앱의 YUV 셰이더에 range 처리를 먼저 넣어야 합니다.
6. 복사 횟수는 viz 안에서 GPU 패스 2회입니다. 하나는 영상 surface의 render pass(YUV→RGB 변환), 다른 하나는 내보낼 IOSurface로의 blit입니다. 둘 다 GPU 프로세스에서 일어나고 메인 스레드 비용은 없습니다. 변환이 필요 없는 진짜 zero-copy는 A2의 몫입니다.
7. 프레임은 **UI 스레드를 거치지 않는** 전용 시퀀스에서 앱으로 넘깁니다. 지금 VJDeck은 외부 메시지 펌프(메인 스레드, 30 Hz heartbeat) 안에서 `OnAcceleratedPaint`를 받습니다. 새 경로에서는 이 지연이 빠집니다.

미러 팝업 방식과 비교한 핵심 차이는 이렇습니다. 프레임이 브라우저 창 자체와 **같은 집계(aggregation)에서** 캡처됩니다. JS(rVFC), WebGL blit, 두 번째 페이지 합성, 메인 스레드 펌프가 경로에서 모두 빠집니다.

## 1. 배경과 목표

현재 경로: 페이지 `<video>` → (rVFC) → 미러 팝업의 WebGL `texImage2D` → 팝업 페이지 합성 → OSR 캡처 → `OnAcceleratedPaint`(메인 스레드) → 덱.

1080p60 프레임 번호 영상으로 잰 "덱이 vsync마다 정확히 1프레임 전진한 비율"은 다음과 같습니다.

| 경로 | 1-step 비율 |
|---|---|
| 브라우저 창 자체 | 83% |
| 현재 방식 (1.10.1) | 40–46% |
| captureStream 미러 (PR #211, 보류) | 63% |

사용자는 미러 팝업 계열을 원하지 않습니다. 목표는 `<video>`의 프레임을 Chromium 엔진 안에서 바로 덱으로 넘기는 것입니다. 수치 목표는 브라우저 창 자체(83%)에 근접하는 것입니다.

## 2. 소스로 확인한 사실

### 2.1 video 프레임 싱크를 캡처 대상으로 지정할 수 있는가 (질문 1)

**된다.**

- `FrameSinkManagerImpl::FindCapturableFrameSink`는 sub-target(region crop)이 없으면 `support_map_`에서 FrameSinkId로 찾기만 합니다. 루트인지 따지지 않으므로, `CompositorFrameSinkSupport`가 있는 모든 싱크(video 싱크 포함)가 대상이 됩니다.
  `C: components/viz/service/frame_sinks/frame_sink_manager_impl.cc:959-988` (마지막 줄 987 `return base::FindPtrOrNull(support_map_, target.frame_sink_id);`)
- video 요소의 프레임 싱크는 일반 `CompositorFrameSinkSupport`입니다.
  - 렌더러의 `SurfaceLayerBridge`가 FrameSinkId를 만들어 브라우저의 `EmbeddedFrameSinkProvider`에 등록합니다.
    `C: third_party/blink/renderer/platform/graphics/surface_layer_bridge.cc:30-39`
  - 브라우저는 이 ID의 client id가 해당 렌더러의 것인지, sink id가 INT32_MAX보다 큰지 검사합니다.
    `C: content/browser/renderer_host/embedded_frame_sink_provider_impl.cc:30-56`
  - 렌더러 client id는 프로세스 id입니다. `C: content/browser/renderer_host/render_process_host_impl.cc:2838-2843`
- CEF OSR도 같은 캡처러를 씁니다. 대상은 브라우저 루트가 아니라 렌더러 위젯의 싱크입니다.
  - `RenderWidgetHostViewBase::CreateVideoCapturer`는 `ChangeTarget(VideoCaptureTarget(GetFrameSinkId()))`를 부릅니다. `C: content/browser/renderer_host/render_widget_host_view_base.cc:400-406`
  - CEF 쪽: `CEF: libcef/browser/osr/video_consumer_osr.cc:33-66`

### 2.2 언제 캡처되는가, 간격, 리프레시, 지연 (질문 1)

- **새 영상 프레임을 잡는 트리거는 "집계 시 damage"입니다.**
  - 새 콘텐츠는 캡처러가 `CapturableFrameSink::Client::OnFrameDamaged`를 받아야 캡처됩니다.
  - 이 호출은 `CompositorFrameSinkSupport::OnSurfaceAggregatedDamage`에서 나옵니다. `C: components/viz/service/frame_sinks/compositor_frame_sink_support.cc:386-405`
  - 그 함수는 `SurfaceAggregator`가 해당 surface를 집계할 때 부릅니다. `C: components/viz/service/display/surface_aggregator.cc:2031-2054`, `C: components/viz/service/surfaces/surface.cc:1038-1045`
  - → 영상이 계속 흘러가려면 **어떤 Display가 페이지 surface 트리를 그리고 있어야** 합니다. VJDeck 메인 탭은 windowed이므로, 이 Display는 탭 NSView의 `BrowserCompositorMac`입니다(2.5 참고).
  - 예외: `Start`, 대상 변경, `RequestRefreshFrame`, 재시도 타이머는 damage 없이 `RefreshInternal` → `MaybeCaptureFrame`으로 직접 캡처를 시도합니다. 첫 프레임이나 일시정지 화면은 이 경로로 나옵니다. `frame_sink_video_capturer_impl.cc:492-502, 669-718`
- **새 영상 프레임마다 캡처되는가: 조건부로 그렇다.**
  - 영상 surface에 새 프레임이 활성화되면, 그 surface를 참조하는 Display가 damage를 받고 다시 그립니다.
    - `SurfaceAggregator::CheckForDisplayDamage`: `C: components/viz/service/display/surface_aggregator.cc:2383-2396`
    - `DisplayDamageTracker::OnSurfaceDamaged`: `C: components/viz/service/display/display_damage_tracker.cc:217-241`
  - 참조 범위(`damage_ranges_`)는 페이지 프레임의 `referenced_surfaces`로 채워집니다. `C: components/viz/service/display/surface_aggregator.cc:2060-2068`
  - Display 주사율은 캡처 빈도의 **상한**일 뿐, 모든 영상 프레임이 잡힌다는 보장은 아닙니다. 다음 단계에서 각각 프레임이 빠질 수 있습니다.
    - 제출: `VideoFrameSubmitter`는 같은 프레임이거나 이전 제출의 ACK를 기다리는 중이면 제출을 건너뜁니다. `C: third_party/blink/renderer/platform/graphics/video_frame_submitter.cc:790-823`
    - 캡처: 오라클 거절, 버퍼 부족. `frame_sink_video_capturer_impl.cc:832-984`
    - 전달: 앱이 버퍼를 오래 쥐면 풀이 비어 다음 프레임이 버려집니다(2.4).
  - Display가 영상보다 느리면 중간 프레임은 당연히 건너뜁니다. 실제 연속성은 프레임 번호 하네스로만 판단합니다(9절).
- **화면 밖이라 그려지지 않는 영상도 캡처할 수 있다.**
  - 참조는 되지만 quad로 그려지지 않는 surface도 prewalk됩니다. copy request는 `CopyUndrawnSurfaces`로 실행됩니다. `C: components/viz/service/display/surface_aggregator.cc:2070-2080, 2101-2106`
  - cc는 트리에 있는 모든 SurfaceLayer의 범위를 `referenced_surfaces`로 보냅니다. 레이어가 화면에 보이는지는 따지지 않습니다. `C: cc/trees/layer_tree_host_impl.cc:2706-2710`
  - 단, `display:none`이나 DOM에서 빠진 요소는 레이어가 없으므로 캡처되지 않습니다.
- **캡처가 켜지면 영상 surface가 따로 그려진다.**
  - 캡처 중인 surface는 부모 패스에 병합되지 않고 별도 render pass가 됩니다. `C: components/viz/service/display/surface_aggregator.cc:896-901, 1013-1016`
  - 그래서 GPU 패스는 render pass 그리기 + 풀 IOSurface로의 blit, 이렇게 2회입니다. blit은 `BlitRequest`로 처리됩니다. `C: components/viz/service/frame_sinks/video_capture/frame_sink_video_capturer_impl.cc:1193-1215, 1239-1300`
- **최소 간격.**
  - `SetMinCapturePeriod`는 1 ms(1000 fps)보다 짧은 값을 1 ms로 올립니다. `frame_sink_video_capturer_impl.cc:333-363`, `C: media/base/limits.h:58`
  - 오라클은 토큰 버킷(용량 = 주기 × 1.5)으로 결정합니다. `C: media/capture/content/smooth_event_sampler.cc` (`SetMinCapturePeriod`, `ConsiderPresentationEvent`), `C: media/capture/content/video_capture_oracle.cc:141-231`
  - 애니메이션 lock-in은 끌 수 있습니다. `C: media/capture/content/video_capture_oracle.h:81-86`
  - **설계 결정**: 최소 간격을 1 ms로 두어 오라클이 빈도 때문에 프레임을 버리지 않게 합니다. 빈도의 상한은 Display가 정합니다.
  - 그래서 `min_frame_interval_us`는 평균 빈도를 제한하는 목표 샘플링 주기입니다. 토큰 버킷이 짧은 몰림을 허용하고, GPU 완료와 IPC 시점도 흔들리므로 콜백 사이 간격이 이 값보다 짧을 수 있습니다(공개 헤더에 명시).
  - 참고로 CEF OSR은 최소 간격을 `1/windowless_frame_rate`로 둡니다(`CEF: libcef/browser/osr/render_widget_host_view_osr.cc:1847-1875`). 지금 미러 경로가 프레임을 잃는 원인 중 하나일 수 있습니다. 실측으로 확인한 것은 아닙니다.
- **리프레시.**
  - damage가 없을 때(일시정지 등) `RequestRefreshFrame`은 즉시 캡처를 시도합니다. 내용이 바뀌지 않았고 조건이 맞으면 마지막 프레임을 되살려(resurrect) 보내고, 아니면 새로 캡처합니다. `frame_sink_video_capturer_impl.cc:544-556, 669-718`
  - 오라클이 거절하면 재시도 타이머가 돕니다. `frame_sink_video_capturer_impl.cc:627-639`
- **지연.**
  - copy request는 그 Display draw 안에서 실행됩니다.
  - mappable SharedImage에 쓸 때는 **GPU 작업이 끝난 뒤에** 결과 콜백이 나갑니다. `C: components/viz/service/display_embedder/skia_output_surface_impl_on_gpu.cc:1085-1110, 1528-1560`
  - 이어서 mojo로 브라우저 프로세스에 전달됩니다.
  - 예상 지연은 Display draw + GPU 완료 + IPC입니다. 실측이 필요합니다.
  - 앱은 받은 즉시 읽어도 됩니다. 지금처럼 찢어짐을 감수할 필요가 없습니다.

### 2.3 요소 → FrameSinkId 전달 방법 (질문 2)

조사한 후보:

| 방법 | 패치 | 평가 |
|---|---|---|
| **CEF 렌더러 코드 + CEF 내부 mojom** (채택) | Chromium 없음 | 렌더러 CEF가 표현식을 main world에서 평가 → `WebElement::FromV8Value` → `blink_glue`에서 `HTMLVideoElement::GetWebMediaPlayer()` → 공개 `WebMediaPlayer::GetSurfaceId()` |
| PiP 가로채기 (`OverlayWindow`를 가짜로 만들어 surface id 받기) | Chromium 없음 | 페이지에 PiP 이벤트와 UI가 생기고(YouTube는 "PiP 재생 중" 표시), 탭당 1개, 사용자 활성화가 필요함. 탈락 |
| 브라우저가 `EmbeddedFrameSinkProviderImpl`의 자식 싱크 목록에서 고르기 | content 패치 | 어느 싱크가 어느 요소인지 알 수 없음(canvas 싱크와 섞임). 탈락 |
| blink에 "surface 바뀜" 알림 훅 추가 | blink 패치 | 재지정 자동화엔 좋지만 1단계엔 과함. JS 트래커가 이미 미디어 이벤트를 보므로 불필요 |

근거:

- `blink_glue.cc`는 CEF 패치로 blink `controller` 컴포넌트 안에서 컴파일됩니다. 그래서 core 헤더를 쓸 수 있습니다.
  - `CEF: patch/patches/component_build.patch:66-72` (→ `C: third_party/blink/renderer/controller/BUILD.gn`)
  - 이미 core 헤더를 include하고 있습니다. `CEF: libcef/renderer/blink_glue.cc:18-37`
- 쓰는 API:
  - `HTMLMediaElement::GetWebMediaPlayer()`: `C: third_party/blink/renderer/core/html/media/html_media_element.h:166`
  - `WebMediaPlayer::GetSurfaceId()`(공개, PiP가 쓰는 것): `C: third_party/blink/public/platform/web_media_player.h:446`. WMPI 구현은 `C: third_party/blink/renderer/platform/media/web_media_player_impl.cc:3669-3673`
  - `WebElement::FromV8Value`: `C: third_party/blink/public/web/web_element.h:79`
  - `WebLocalFrame::ExecuteScriptAndReturnValue`: `C: third_party/blink/public/web/web_local_frame.h:432-433`
- surface layer는 메타데이터를 받는 시점(`OnMetadata`)에 켜집니다. 그래서 `loadedmetadata` 전에는 surface id가 없습니다(→ `NO_SURFACE` 상태). `web_media_player_impl.cc:2167, 2206-2240`
- 새 미디어를 로드하면 새 `WebMediaPlayerImpl`과 새 `SurfaceLayerBridge`, 곧 **새 FrameSinkId**가 생깁니다. 그러므로 `Retarget`이 필요합니다.
  - 해상도가 바뀌면 LocalSurfaceId만 새로 나고 FrameSinkId는 그대로입니다. `C: third_party/blink/renderer/platform/graphics/video_frame_submitter.cc:812-818`
- CEF 브라우저↔렌더러 통로는 CEF 자체 `cef.mojom`의 `RenderFrame` 인터페이스입니다. 응답이 있는 호출의 선례는 `SendCommandWithResponse`입니다.
  - `CEF: libcef/common/mojom/cef.mojom:52-85`
  - `CEF: libcef/browser/frame_host_impl.cc:405-421`
  - `CEF: libcef/renderer/frame_impl.cc:851-872`
- VJDeck 쪽 사정:
  - 헬퍼에 render-process 훅이 없습니다(`APP: Tools/CEFHelper/main.mm:28`, `CefExecuteProcess(..., nullptr, ...)`).
  - JS→네이티브 통신은 콘솔 메시지뿐입니다(`APP: Sources/WebBrowser/CEF/VJDeckCEFTabController.mm:474-508`).
  - 그래서 **브라우저가 시작하고 표현식으로 요소를 지정하는** 방식이 앱 변경이 가장 적습니다. 헬퍼 코드는 건드리지 않아도 됩니다.

### 2.4 출력 형식, 풀, 수명, 색공간, 해상도 (질문 3)

- **형식.**
  - ARGB, NV12, RGBAF16, I420을 지원합니다. `frame_sink_video_capturer_impl.cc:102-140, 287-331`
  - NV12와 RGBAF16은 SharedImage 풀(`kPreferMappableSharedImage`)에서만 됩니다. `frame_sink_video_capturer_impl.cc:461-476`
  - macOS에서 ARGB는 BGRA로 나옵니다. CEF OSR의 매핑을 그대로 씁니다. `CEF: libcef/browser/osr/video_consumer_osr.cc:130-140`
- **색공간.** 출력은 늘 **변환된 결과**이고, 원본 영상의 색공간이나 HDR 메타데이터는 따라오지 않습니다.
  - 풀의 색공간: ARGB = sRGB, RGBAF16 = 선형 sRGB(확장 범위), NV12 = REC709. `frame_sink_video_capturer_impl.cc:114-136`
  - `CreateREC709()`는 **limited range**입니다. `C: ui/gfx/color_space.h:257-260`
  - 프레임 정보에는 결과 색공간이 들어 있습니다. `frame_sink_video_capturer_impl.cc:1616`
  - HDR을 살리려면 RGBAF16을 써야 합니다(나중 과제).
- **해상도.**
  - 영상 싱크의 CompositorFrame 크기는 `video_frame->natural_size()`이고(회전 반영), `device_scale_factor = 1`입니다. `C: third_party/blink/renderer/platform/graphics/video_frame_submitter.cc:795-818, 980`
  - 그래서 요소의 CSS 크기나 페이지 줌과 상관없이 **영상 원본(자연) 해상도**로 받습니다.
  - 해상도 제약을 `min 2×2 ~ max 7680×4320`, `use_fixed_aspect_ratio=false`로 두면 캡처 크기가 원본 크기가 됩니다. `C: media/capture/content/capture_resolution_chooser.cc:154-199`
  - 원본이 max를 넘을 때 축소하면서 종횡비가 유지되는지는 실측이 필요합니다.
- **풀과 수명.**
  - `kDesignLimitMaxFrames=10`은 설계 기준이고, 풀 용량은 11입니다. `C: components/viz/service/frame_sinks/video_capture/frame_sink_video_capturer_impl.h:175-190`
  - 실제로는 풀에 예약된 버퍼가 용량에 닿으면 새 버퍼를 거절합니다. `C: components/viz/service/frame_sinks/video_capture/mappable_shared_image_video_frame_pool.cc:39-52`
  - 거절된 프레임은 버립니다("PipelineLimited"). 이 경로는 **capture counter가 증가하기 전에** 반환되므로, counter의 빈 번호로는 이 드롭이 보이지 않습니다. `frame_sink_video_capturer_impl.cc:941-984`
  - 첫 프레임에서 버퍼를 못 받으면 캡처러가 스스로 멈추고 `OnStopped`를 보냅니다. 새 API는 이를 `CAPTURE_FAILED`로 알립니다. `frame_sink_video_capturer_impl.cc:505-540, 941-957`
  - 소비자가 `Done()`을 부르거나 콜백 파이프를 닫으면 `NotifyFrameReleased`가 불리고 버퍼가 풀로 돌아갑니다. `frame_sink_video_capturer_impl.cc:1618-1637`, `C: components/viz/service/frame_sinks/video_capture/in_flight_frame_delivery.cc`(소멸자에서 `Done()`)
  - CEF OSR은 콜백이 끝나면 바로 `Done()`을 부릅니다. `CEF: libcef/browser/osr/video_consumer_osr.cc:13-26, 102`
  - 새 API는 이를 **참조 카운트 임대(lease)** 로 바꿉니다. 앱이 다 쓸 때까지 버퍼를 붙잡을 수 있습니다.
- **타임스탬프.**
  - `info->timestamp`는 영상 PTS가 아닙니다. 첫 캡처 프레임부터 잰 오라클 시간입니다. `frame_sink_video_capturer_impl.cc:1586-1593`
  - 예상 표시 시각은 `metadata.reference_time`에 있습니다.
  - 영상 PTS가 필요하면 rVFC의 `mediaTime`을 쓰거나 패치를 더해야 합니다. 덱 동작에는 필요 없다고 봅니다.

### 2.5 숨김, 가림, 화면 밖 (질문 4)

영상이 멈추는 지점은 세 군데입니다.

1. **VideoFrameSubmitter의 제출 중단**
   - `ShouldSubmit() = (is_surface_visible_ && is_page_visible_) || force_submit_`: `video_frame_submitter.cc:916-919`
   - BeginFrame 구독도 같은 조건을 따릅니다. `video_frame_submitter.cc:226-234, 708-753`
   - `is_surface_visible_`은 cc의 `SurfaceLayerImpl::WillDraw` 변화로 정해집니다. 그래서 스크롤로 화면 밖에 나가면 false가 됩니다. `C: cc/layers/surface_layer_impl.cc:168-192`
   - `is_page_visible_`은 WMPI의 `OnPageHidden`/`OnPageShown`이 정합니다. `web_media_player_impl.cc:2644-2709`
   - `force_submit_`은 지금 **PiP일 때만** 켜집니다. `web_media_player_impl.cc:869-899, 2219-2226`
2. **WebMediaPlayerImpl의 숨김 최적화**
   - 페이지가 `kHidden`이면 `ShouldPausePlaybackWhenHidden`이 일시정지를 정합니다. `web_media_player_impl.cc:3712-3755`
   - `ShouldDisableVideoWhenHidden`은 영상 트랙을 끕니다. 소리와 영상이 다 있는 미디어이고, 길이 5.5초 미만이거나 키프레임 간격이 짧을 때입니다. `web_media_player_impl.cc:3757-3791`, `web_media_player_impl.h:384`
   - 데스크톱의 `IsBackgroundMediaSuspendEnabled()` 기본값은 false입니다. `C: content/public/renderer/render_frame_media_playback_options.cc:16-35`
   - 하지만 트랙 끄기는 별개 조건이라 숨김 탭에서도 일어날 수 있습니다.
   - `IsVideoBeingCaptured()`는 canvas나 captureStream으로 프레임을 요청했을 때만 참입니다. viz 캡처와는 상관없습니다. `web_media_player_impl.cc:4117-4120`
3. **Display가 그리지 않음**: 2.2의 전제가 깨지는 경우입니다.

막는 방법:

- **(1)의 페이지 숨김, (2), (3)**: `WebContents::IncrementCapturerCount(gfx::Size(), stay_hidden=true, ...)`. Chromium 패치 없이 공개 API로 됩니다.
  - 호출하면 페이지 상태가 `kHiddenButPainting`이 됩니다. `C: content/browser/web_contents/web_contents_impl.cc:2867-2905, 5358-5378`
  - 미디어 delegate는 이 상태를 "숨김 아님"으로 봅니다. 그래서 **페이지 숨김에 따른** 일시정지, 트랙 끄기, `is_page_visible=false`는 일어나지 않습니다. `C: content/renderer/media/renderer_web_media_player_delegate.cc:58-75, 187-233`
  - 예외: 프레임 단위 숨김 정지는 별개입니다. 권한 정책 `media-playback-while-not-visible`이 꺼진 프레임은 프레임이 숨겨지면 `IsFrameHidden()`으로 멈춥니다. 페이지 가시성과 상관없는 조건이라 이 방법으로는 막지 못합니다. `web_media_player_impl.cc:3715-3717, 3793-3802`, `C: third_party/blink/renderer/core/html/media/html_media_element.cc:713-719`
  - 뷰는 `ShowWithVisibility`로 계속 그립니다. `web_contents_impl.cc:5525-5555`
  - macOS windowed 뷰에서는 `RenderWidgetHostViewMac::ShowWithVisibility`가 `BrowserCompositorMac` 상태를 바꿉니다. 부모 UI 레이어가 있으면 `UseParentLayerCompositor`, 없으면 `HasOwnCompositor`가 됩니다. 어느 쪽이든 실제로 계속 그리는지는 실측으로 확인합니다(위험 1).
    - `C: content/browser/renderer_host/render_widget_host_view_mac.mm:555-561, 589`
    - `C: content/browser/renderer_host/browser_compositor_view_mac.mm:214-229`
  - CEF OSR의 `WasHidden`도 `WebContents::WasHidden`을 거치므로 똑같이 동작합니다. `CEF: libcef/browser/osr/browser_platform_delegate_osr.cc:290-301`
  - 스크립트에는 계속 `document.hidden == true`로 보입니다. 사이트가 "숨김이면 멈춤" 로직을 따로 갖고 있으면 그건 남습니다. 지금 트래커의 blur 보류(Focus.js) 같은 대응은 계속 필요합니다.
- **(1)의 화면 밖(surface 안 보임)**: Chromium 패치 `vjdeck_video_export`가 맡습니다.
  - `WebMediaPlayer::SetForceSubmitForExternalCapture(bool)`를 추가하고, PiP용 force-submit과 OR로 합칩니다.
  - 영상이 뷰포트 밖에 있어도 제출을 계속하고, 2.2의 undrawn 복사 경로로 캡처됩니다.
  - 주의할 점(위험 3): force-submit이면 `may_throttle_if_undrawn_frames`가 켜집니다(`video_frame_submitter.cc:984`). 그리지 않은 프레임이 3장을 넘으면 viz가 BeginFrame을 줄입니다(`compositor_frame_sink_support.cc:1546-1553`, `.h:86`). 캡처용으로 그리면 drawn으로 표시되므로(`surface_aggregator.cc:1508-1512`) 매 프레임 캡처하면 걸리지 않습니다. 캡처가 빠질 때만 걸립니다.

**지금 VJDeck은 이렇게 처리합니다.**

- 메인 탭은 windowed(`SetAsChild`, Alloy)입니다. `APP: Sources/WebBrowser/CEF/VJDeckCEFTabController.mm:782-790`
- 덱에 연결된 탭과 선택된 탭은 NSView를 숨기지 않고 덮어 두기만 합니다. 나머지 탭은 `isHidden`입니다. `APP: Sources/WebBrowser/Views/WebBrowserTabHostView.swift:189-196`
  - Chromium은 NSView가 숨겨졌거나 창이 없으면 `kHidden`으로 봅니다. `C: content/app_shim_remote_cocoa/web_contents_view_cocoa.mm:557-568`
  - 그래서 연결된 탭은 지금도 "보임" 상태로 돌고, 다른 탭은 숨김입니다.
- `WasHidden`은 부르지 않습니다.
- 스위치는 `disable-background-timer-throttling`, `disable-renderer-backgrounding`, `disable-backgrounding-occluded-windows`, `autoplay-policy=no-user-gesture-required`입니다. `APP: Sources/WebBrowser/CEF/VJDeckCEFRuntime.mm:222-231`
- 새 설계에서는 `keep_painting_when_hidden`을 켜 두면 탭 NSView를 숨겨도 됩니다. 덮어 두기 규칙을 없앨지는 실측 후 정합니다.

### 2.6 샌드박스 ON에서 IOSurface 넘기기 (질문 5)

- 경로는 GPU 프로세스(풀 IOSurface) → mojo `GpuMemoryBufferHandle` → 브라우저 프로세스입니다. 렌더러는 거치지 않습니다.
  - `CloneHandleForDelivery`: `C: components/viz/service/frame_sinks/video_capture/mappable_shared_image_video_frame_pool.cc:59-66`
  - `GpuMemoryBufferHandle::io_surface()`: `C: ui/gfx/gpu_memory_buffer_handle.h:195`
  - IOSurface는 mach send right로 전달됩니다. `C: ui/gfx/mojom/native_handle_types.mojom:91-93`
- CEF OSR 공유 텍스처가 **정확히 같은 경로**입니다(`CEF: libcef/browser/osr/video_consumer_osr.cc:184-191`). VJDeck은 샌드박스 ON 상태에서 이미 이 경로로 미러를 받고 있습니다. 새로 생기는 샌드박스 문제는 없습니다.
- 렌더러가 보낸 FrameSinkId는 믿지 않습니다. 브라우저에서 두 가지를 검증합니다.
  - client id가 그 프레임의 위젯 client id와 같은지. 위젯과 embedded sink의 client id는 모두 렌더러 프로세스 id입니다. `C: content/browser/renderer_host/render_widget_host_impl.cc:631-637`
  - sink id가 INT32_MAX보다 큰지(EmbeddedFrameSinkProvider 규칙과 같음)
- 이 검사가 막는 범위는 **다른 렌더러 프로세스**의 싱크까지입니다.
  - 같은 프로세스 안의 다른 싱크는 구별하지 못합니다. canvas 싱크나, 프로세스를 같이 쓰는 다른 페이지의 video 싱크가 여기에 해당합니다.
  - viz도 일반 대상에서는 소속을 따지지 않습니다. `frame_sink_manager_impl.cc:959-988`
  - 브라우저는 그 싱크가 video 싱크인지도 확인하지 않습니다.
  - **잔여 위험(실험 단계에서 수용):** 손상된 렌더러는 같은 프로세스의 다른 embedded 싱크(canvas, 프로세스를 같이 쓰는 다른 페이지의 video)를 지정해 앱이 받게 할 수 있습니다.
    - 그 렌더러는 이미 그 페이지들의 메모리를 갖고 있습니다. 하지만 그 내용을 VJDeck의 덱이나 외부 출력으로 내보내게 하는 것은 별개의 권한입니다.
    - 신뢰 가정: VJDeck은 사용자가 직접 연 페이지를 사용자의 출력으로 보내는 앱입니다. 이 정도 위험은 받아들이되, 공개 API로 굳히기 전에 다시 봅니다.
  - 더 막으려면 브라우저가 등록 정보로 프레임과 싱크의 연관을 확인해야 합니다. 예를 들어 `EmbeddedFrameSinkProviderImpl` 등록 시 부모 싱크와 video 여부를 기록하는 content 패치가 필요합니다. 1단계 범위 밖입니다.
- 정상 렌더러에서는 CEF 렌더러 코드가 요소를 한 번 더 확인합니다. 표현식이 돌려준 요소가 DOM에 연결돼 있고 **그 프레임의 문서**에 속해야 합니다(`element.IsConnected()`, `element.GetDocument().GetFrame() == frame`). 같은 출처 iframe의 video를 가리켜도 `INVALID_TARGET`으로 거절합니다.

### 2.7 CEF 기존 패치와의 관계 (질문 6)

- `patch.cfg`에는 120개 패치가 있습니다.
  - 캡처러를 고치는 패치 `viz_capture_3826`이 이미 들어가 있습니다. 저장해 둔 프레임의 capture version을 비교해, 버전이 바뀐 뒤에는 옛 프레임을 다시 표시하거나 되살리지 않게 합니다. `CEF: patch/patch.cfg:567-572`, `CEF: patch/patches/viz_capture_3826.patch:5-23`, 적용 결과는 `frame_sink_video_capturer_impl.cc:1683-1703`
    - 실패한 캡처를 오라클에 완료로 알리는 코드는 이 패치가 아니라 Chromium 본체에 있습니다. `frame_sink_video_capturer_impl.cc:1563-1584`
    - 우리 설계는 캡처 대상마다 캡처러를 새로 만들므로 이 패치에 기대지 않습니다(3절).
  - `webkit_move_pip`는 Document PiP 옵션이라 우리 변경과 파일이 겹치지 않습니다.
  - 우리 Chromium 패치(WMPI 3파일)와 같은 파일을 고치는 기존 패치는 없습니다. `grep` 결과입니다.
- `patcher.py`는 각 패치를 `git apply --reverse --check`로 먼저 확인하고, 이미 적용된 것은 건너뜁니다(`CEF: tools/git_util.py:182-184`). 그래서 이미 패치된 트리에 우리 항목만 더해도 안전합니다.
- `cef_create_projects`(gclient_hook)는 두 단계를 돕니다(`CEF: tools/gclient_hook.py:32-38`).
  1. `version_manager.py -u --fast-check`: 번역 파일과 실험용 API 해시를 갱신합니다.
  2. `patcher.py`
  - 그러므로 공개 헤더를 추가해도 생성물(capi, cpptoc/ctocpp, `cef_paths.gypi`)을 패치에 넣을 필요가 없습니다.
- 공개 API는 `CEF_API_ADDED(CEF_EXPERIMENTAL)` / `added=experimental`로 넣습니다. 버전 번호나 해시를 새로 정하지 않아도 됩니다. `CEF: include/cef_api_hash.h:61-71`, 선례 `CEF: include/cef_browser.h:1108-1123`

**패치 관리 방식(결정):**

| 위치 | 내용 | 적용 방법 |
|---|---|---|
| `patches/cef/*.patch` | CEF 트리 변경(공개 API, libcef, mojom, `patch.cfg` 항목, 번역기 타입 등록) | `git -C src/cef apply -p0` |
| `patches/chromium/vjdeck_video_export.patch` | Chromium 변경(blink WMPI) | `src/cef/patch/patches/`로 복사. `patch.cfg` 항목은 CEF 패치가 **맨 끝에** 추가하므로, CEF의 patcher와 `patch_updater.py`가 다른 패치처럼 다룸 |

적용 순서는 CEF 패치 → Chromium 패치 복사 → `cef_create_projects.sh` → 빌드입니다. 스크립트(`scripts/apply-patches.sh`)는 빌드가 끝난 뒤 만듭니다.

Chromium 패치를 `patch.cfg`에 넣는 이유는 두 가지입니다.

- 리베이스 때 CEF의 `patch_updater.py`(fuzz 처리, 재저장)를 그대로 쓸 수 있습니다.
- `patcher.py`가 이미 적용된 패치를 건너뛰므로 재실행해도 안전합니다.

`patch.cfg` 항목을 맨 끝에 두면 upstream이 중간에 항목을 넣어도 충돌하지 않습니다. 패치가 커지면 chromiumembedded/cef를 포크해 브랜치로 관리하는 쪽(automate-git `--url`)으로 옮깁니다.

## 3. 채택한 설계와 데이터 흐름

```
[앱 메인 스레드]                                   [CEF 브라우저 UI 스레드]
트래커 보고(활성 소스 변경) ──StartVideoExport(frame, "window.__vjdeckExportTarget", settings, handler)──▶
                                                    IncrementCapturerCount(stay_hidden) (옵션)
                                                    RenderFrame.ResolveVideoFrameSink(export_id, expr, keep_offscreen) ──▶ [렌더러]
                                                                                    main world 평가 → HTMLVideoElement
                                                                                    → 같은 문서·연결 여부 확인
                                                                                    → WebMediaPlayer::GetSurfaceId()
                                                                                    → export_id별 기록, force-submit 갱신
                                                    ◀── (STARTED, FrameSinkId, natural size)
                                                    FrameSinkId 검증 → 이전 소비자 종료 완료 대기
                                                    → OnVideoExportStatus(STARTED)
                                                    → CreateVideoCapturer → [캡처 시퀀스] 새 소비자 Start(BGRA, SI 풀)

[렌더러] VideoFrameSubmitter ──CompositorFrame(자연 크기)──▶ [viz: video CompositorFrameSinkSupport]
[viz] 탭 Display가 페이지+영상 집계 → OnFrameDamaged → CopyOutputRequest
      → 영상 render pass(YUV→RGB) → BlitRequest로 풀 IOSurface(BGRA)에 기록 → GPU 완료 대기
      ──mojo OnFrameCaptured(IOSurface mach port)──▶ [CEF 캡처 시퀀스(스레드 풀, USER_BLOCKING)]
      → CefVideoExportHandler::OnVideoFrame(info, lease)  (UI 스레드 안 거침)
[앱] IOSurface → CVPixelBuffer(lease를 attachment로 붙임) → 프레임 저장소 → 덱/Master/Syphon
      마지막 참조 해제 → lease 소멸 → Done() → 풀로 반환
```

세션과 순서 보장:

- 내보내기마다 브라우저가 `export_id`를 정합니다. 렌더러는 요소를 `export_id`별로 기록합니다.
  - 브라우저→렌더러 메시지는 순서가 지켜집니다(`SendToRenderFrame`, `ExecuteOnLocalFrame` 모두 FIFO). 그래서 뒤에 보낸 `Retarget`이나 `ReleaseVideoExport`가 앞의 요청을 덮어씁니다.
  - 해제가 브라우저 객체의 생존에 기대지 않습니다. 렌더러는 브라우저 연결이 끊기면(내비게이션, BFCache 진입, detach, 복구 가능한 연결 오류) 기록을 모두 지우고 살아 있는 플레이어의 force-submit을 다시 계산합니다.
  - 브라우저도 같은 연결이 끊기면 그 프레임의 내보내기를 모두 `FRAME_GONE`으로 끝냅니다(`CefFrameHostImpl::OnRenderFrameDisconnect`, `DetachRenderFrame`에서 알림). CEF가 나중에 다시 연결해도 내보내기를 되살리지 않습니다. 렌더러 기록이 이미 지워졌기 때문입니다. 앱이 새로 시작합니다.
  - 알림은 teardown 도중에 오므로 실제 종료는 UI 작업으로 미룹니다. 그 사이에 실행되는 `Retarget`(예: 앱이 `OnFrameDetached` 안에서 부른 것)은 알림 때 세운 플래그로 막습니다. 막지 않으면 재연결 큐에 들어가 새 연결에서 JS를 실행한 뒤에야 해제됩니다.
  - 연결이 끊기기 전에 큐에 들어온 요청은 JS를 실행하지 않고 `FRAME_GONE`으로 답합니다. 연결마다 번호(epoch)를 두어 구별하고, JS 실행 전과 후에 모두 확인합니다.
- `Retarget`은 UI 스레드에서 불러도 항상 UI 작업으로 게시합니다. 그래서 다른 스레드에서 `StartVideoExport`가 게시한 시작보다 먼저 실행되지 않고, 마지막으로 부른 표현식이 최종 대상이 됩니다.
- 캡처 대상마다 캡처러와 소비자를 **새로** 만듭니다(같은 싱크면 그대로 둠).
  - 이전 소비자의 `Shutdown`이 캡처 시퀀스에서 끝난 뒤에야 UI 스레드에서 새 상태를 알리고 새 소비자를 시작합니다(`PostTaskAndReply`).
  - 그래서 상태 알림 뒤에 이전 대상의 프레임이 오지 않습니다. 끝내는 상태(`STOPPED` 등) 뒤에는 프레임이 아예 오지 않습니다.
- force-submit은 렌더러가 관리합니다.
  - 요소의 **현재** 플레이어가 그 싱크의 주인일 때만 바꿉니다. 같은 요소에서 `src`만 바뀐 경우, 옛 싱크를 해제해도 새 플레이어의 플래그는 건드리지 않습니다.
  - 같은 싱크를 여러 내보내기가 잡으면 하나라도 원하는 동안 켜 둡니다.

재지정:

- 페이지가 요소를 바꾸거나 새 미디어를 로드하면, 트래커가 `loadedmetadata`/`emptied`에서 알립니다.
- 앱은 `CefVideoExport::Retarget(expr)`을 부릅니다. 빈 표현식은 CEF가 생성하는 래퍼가 막으므로(디버그에서는 `DCHECK`) 넘기지 않습니다. `StartVideoExport`의 frame, 표현식, 핸들러도 필수입니다.
- 재지정이 실패하면(`NOT_A_VIDEO`, `NO_SURFACE`, `INVALID_TARGET`) 캡처를 멈추고 그 상태를 알립니다. 이전 영상을 계속 보내지 않습니다. 다음 `Retarget`이 성공하면 다시 시작합니다.

종료:

- 다음 중 하나가 일어나면 끝납니다.
  - `Stop()`
  - 프레임이 사라짐: `RenderFrameDeleted`, 활성 상태 이탈(`RenderFrameHostStateChanged`, BFCache 포함), 같은 RFH에서의 cross-document 내비게이션, `WebContentsDestroyed`, 렌더러 응답 콜백 유실, CEF 프레임 연결 끊김(복구 가능한 오류 포함)
  - 캡처 실패: GPU 합성 꺼짐, 캡처러가 스스로 멈춤, GPU 프로세스 연결 끊김 → `CAPTURE_FAILED`
- 종료 순서: 렌더러에 `ReleaseVideoExport`(프레임이 남아 있을 때) → capturer count 해제 → 프레임 감시 중단 → 소비자 종료 완료 대기 → `OnVideoExportStatus` → 핸들러·프레임·브라우저 참조 해제
- 수명
  - 진행 중인 내보내기는 스스로를 붙잡습니다. 앱이 참조를 놓아도 멈추지 않으므로, 끝낼 때는 `Stop()`을 불러야 합니다. 브라우저가 닫히면 `WebContentsDestroyed`로 끝납니다.
  - 렌더러 응답 콜백은 약한 참조로 묶습니다. 렌더러가 끝내 답하지 않아도, 끝난 내보내기는 해제됩니다.
  - 마지막 상태를 알린 뒤 핸들러 참조를 놓습니다. 그래서 앱 핸들러가 내보내기를 쥐고 있어도 순환 참조가 남지 않습니다.
  - CEF 런타임 종료 중에는 마지막 상태가 전달되지 않을 수 있습니다. 캡처 시퀀스가 `SKIP_ON_SHUTDOWN`이기 때문입니다.
  - 그래서 앱은 `CefShutdown()` 전에 다음 순서를 지킵니다(공개 헤더에 명시).
    1. 모든 내보내기에 `Stop()`을 부릅니다.
    2. 각 내보내기의 마지막 상태 알림이 올 때까지 CEF 메시지 루프를 계속 돌립니다. `IsActive()`는 정리가 끝나기 전에 false가 되므로 기다리는 조건으로 쓰지 않습니다.
    3. 쥐고 있는 lease를 모두 놓습니다.
  - UI 스레드에서 동기로 기다리면 교착되므로, 앱 종료 절차를 비동기로 짭니다.

## 4. CEF 공개 API

전체는 [`patches/cef/0001-video-frame-export.patch`](../patches/cef/0001-video-frame-export.patch)의 `include/cef_video_export.h`, `include/cef_browser.h`, `include/internal/cef_types.h`에 있습니다. 요약:

```cpp
// CefBrowserHost (아무 스레드에서나 호출 가능)
/*--cef(added=experimental)--*/
virtual CefRefPtr<CefVideoExport> StartVideoExport(
    CefRefPtr<CefFrame> frame,
    const CefString& element_expression,     // main world에서 평가, HTMLVideoElement를 반환해야 함
    const CefVideoExportSettings& settings,
    CefRefPtr<CefVideoExportHandler> handler) = 0;

/*--cef(source=library,added=experimental)--*/
class CefVideoExport : public virtual CefBaseRefCounted {
  virtual void Stop() = 0;
  virtual void Retarget(const CefString& element_expression) = 0;
  virtual void RequestRefresh() = 0;
  virtual bool IsActive() = 0;
};

/*--cef(source=client,added=experimental)--*/
class CefVideoExportHandler : public virtual CefBaseRefCounted {
  // UI 스레드
  virtual void OnVideoExportStatus(CefRefPtr<CefVideoExport>, cef_video_export_status_t,
                                   const CefSize& natural_size) {}
  // 캡처 스레드(UI 아님). info.shared_texture_io_surface = IOSurfaceRef, GPU 쓰기 완료 상태.
  virtual void OnVideoFrame(CefRefPtr<CefVideoExport>, const CefAcceleratedPaintInfo& info,
                            CefRefPtr<CefVideoFrameLease> frame) = 0;
};

/*--cef(source=library,added=experimental)--*/
class CefVideoFrameLease : public virtual CefBaseRefCounted {
  virtual int64_t GetCaptureCounter() = 0;   // 마지막 참조 해제 = 버퍼 반환. 드롭 측정용 아님(2.4)
};

typedef struct _cef_video_export_settings_t {
  size_t size;
  int max_width, max_height;          // 0 = 자연 크기(최대 7680x4320)
  int64_t min_frame_interval_us;      // 0 = 새 프레임마다. 평균 빈도용 목표 주기, 엄격한 최소 간격 아님(2.2)
  int keep_painting_when_hidden;      // IncrementCapturerCount(stay_hidden=true)
  int keep_submitting_when_offscreen; // Chromium 패치 필요
} cef_video_export_settings_t;

typedef enum {
  CEF_VIDEO_EXPORT_STATUS_STARTED,          // 대상 확정, 이후 프레임은 이 대상
  CEF_VIDEO_EXPORT_STATUS_NOT_A_VIDEO,      // 일시 정지, Retarget 가능
  CEF_VIDEO_EXPORT_STATUS_NO_SURFACE,       // 일시 정지, loadedmetadata 뒤 Retarget
  CEF_VIDEO_EXPORT_STATUS_INVALID_TARGET,   // 일시 정지(다른 문서의 요소, 잘못된 싱크)
  CEF_VIDEO_EXPORT_STATUS_FRAME_GONE,       // 끝
  CEF_VIDEO_EXPORT_STATUS_STOPPED,          // 끝
  CEF_VIDEO_EXPORT_STATUS_CAPTURE_FAILED,   // 끝(새 내보내기로 재시도)
  ...
} cef_video_export_status_t;
```

설계 메모:

- 프레임 설명은 **기존 `CefAcceleratedPaintInfo`를 재사용**합니다. 번역기가 이미 지원하는 타입이고, 앱의 기존 OSR 처리 코드를 거의 그대로 쓸 수 있습니다. 새 구조체는 설정 하나만 추가합니다.
- `CefRenderHandler`에 콜백을 더하지 않고 별도 핸들러를 둔 이유는 세 가지입니다.
  - 내보내기는 windowed 브라우저에서도 동작합니다(VJDeck 메인 탭은 windowed).
  - 한 브라우저에서 여러 영상을 동시에 내보낼 수 있어야 합니다.
  - 스레드 계약이 다릅니다. 이 콜백은 UI 스레드가 아닙니다.
- 1단계 형식은 BGRA만 지원합니다. 이후 확장 후보는 이렇습니다.
  - NV12: `cef_color_type_t`에 값 추가, 또는 `CefVideoExportSettings.format`
  - 결과 색공간과 `reference_time` 노출
- 표현식 방식이라 트래커는 `window.__vjdeckExportTarget = videoEl`처럼 요소만 정해 두면 됩니다. 페이지 스크립트도 이 변수를 바꿀 수 있지만, 그 프레임 문서의 HTMLVideoElement만 받으므로 영향은 작습니다(위험 7).
- 상태 알림과 프레임의 순서, 그리고 수명 규칙은 공개 헤더 주석에 적었습니다(3절 "세션과 순서 보장").
- 앱은 CEF 헤더, wrapper, 프레임워크를 모두 같은 커스텀 빌드에서 가져와야 합니다. experimental API를 추가하면 experimental API 해시가 바뀌기 때문입니다. `CEF: include/cef_api_hash.h:44-70`

## 5. 패치 대상 파일과 규모

**Chromium (`patches/chromium/vjdeck_video_export.patch`, 3파일 +34/−2)**

| 파일 | 변경 |
|---|---|
| `third_party/blink/public/platform/web_media_player.h` | `virtual void SetForceSubmitForExternalCapture(bool) {}` |
| `third_party/blink/renderer/platform/media/web_media_player_impl.h` | override, `force_submit_for_external_capture_` |
| `third_party/blink/renderer/platform/media/web_media_player_impl.cc` | `OnDisplayTypeChanged`와 `ActivateSurfaceLayerForVideo`의 force-submit 계산에 OR, 새 메서드 |

**CEF 트리 (`patches/cef/0001-video-frame-export.patch`, 19파일 +1434/−2)**

| 파일 | 변경 | 규모 |
|---|---|---|
| `include/cef_video_export.h` (신규) | 공개 API 3클래스, 순서·수명·종료 계약 | 137 |
| `include/cef_browser.h` | `StartVideoExport` | 24 |
| `include/internal/cef_types.h`, `cef_types_wrappers.h` | 상태 enum, 설정 구조체, 래퍼 | 81 |
| `tools/cef_parser.py` | `CefVideoExportSettings`를 simple type으로 등록 | 3 |
| `libcef/browser/video_export/video_export_impl.{h,cc}` (신규) | 세션별 캡처러·소비자, lease, 프레임 감시, 연결 끊김·실패 처리 | 833 |
| `libcef/browser/browser_host_base.{h,cc}` | API 진입점 | 23 |
| `libcef/browser/frame_host_impl.{h,cc}` | 렌더러 호출, 연결 끊김 알림 | 62 |
| `libcef/common/mojom/cef.mojom`, `BUILD.gn` | `ResolveVideoFrameSink`, `ReleaseVideoExport` | 20 |
| `libcef/renderer/frame_impl.{h,cc}` | 표현식 평가, 문서 확인, `export_id`별 기록, force-submit 집계, 연결 끊김 정리, 컨텍스트 대기 큐 재진입 보호(기존 CEF 코드 수정) | 223 |
| `libcef/renderer/blink_glue.{h,cc}` | `GetVideoElementPlayer` | 17 |
| `BUILD.gn`, `patch/patch.cfg` | 소스 목록, `//components/viz/host` 의존성, Chromium 패치 등록 | 11 |
| 번역기 생성물(capi, cpptoc/ctocpp, `cef_paths.gypi`) | `cef_create_projects`가 자동 생성. 패치에 넣지 않음 | 약 1000 (추정) |

남은 빈칸과 알려진 한계:

- Windows/Linux 핸들(`TODO(vjdeck)`). 지금은 프레임을 버립니다.
- 결과 색공간과 `reference_time` 노출(`TODO(vjdeck)`)
- GPU 프로세스가 재시작되면 자동으로 다시 붙지 않고 `CAPTURE_FAILED`로 끝납니다. 앱이 새 내보내기를 시작합니다.
- 렌더러가 JS 평가 중 멈추면(무한 루프 등) 응답이 올 때까지 상태 알림이 없습니다. 시간 제한은 두지 않았습니다. 그 경우에도 `Stop()`은 바로 동작합니다.
- 스크립트 컨텍스트가 아직 없는 프레임에서는, 대기 중인 요청이 컨텍스트 생성 콜백(`OnContextCreated`, Blink `LocalWindowProxy::Initialize` 안) 안에서 표현식을 실행합니다. CEF 기본 `ExecuteJavaScript`도 같은 큐로 같은 시점에 실행하므로 새로 생기는 위험은 아닙니다. 다만 그 안에서 자기 iframe을 지우는 표현식은 Blink 초기화를 깨뜨릴 수 있으니 쓰지 않습니다. 트래커가 쓰는 변수 읽기 표현식은 해당하지 않습니다.
- 연결 오류 뒤 CEF가 다시 연결해도 내보내기를 되살리지 않습니다(`FRAME_GONE`으로 끝남). 다시 연결된 같은 문서에서 이어 가려면 앱이 새로 시작합니다.
- `STARTED` 상태 핸들러 안에서 앱이 중첩 메시지 루프를 돌려 연결 해제까지 처리하면, 종료 직전에 캡처가 잠깐 시작될 수 있습니다. 순서 계약(마지막 상태 뒤 프레임 없음)은 지켜집니다. 상태 핸들러에서 중첩 루프를 돌리지 않습니다.
- `WebMediaPlayerMS`(WebRTC `<video>`)는 surface id를 주므로 캡처는 됩니다. 하지만 새 force-submit 플래그를 구현하지 않아 화면 밖으로 나가면 멈춥니다. 1단계 지원 범위에서 뺍니다. `C: third_party/blink/renderer/modules/mediastream/web_media_player_ms.cc:707-709`

## 6. VJDeck 앱 쪽 변경

0. **선행 작업**: OBS CEF 7871을 우리 빌드로 바꿉니다(README 단계 0). 이 설계와 별개로 먼저 해야 합니다.
1. **네이티브 연결** (`VJDeckCEFTabController.mm`)
   - `CefVideoExportHandler`를 구현합니다.
   - 트래커가 활성 소스 변경을 보고하면 `StartVideoExport(mainFrame, "window.__vjdeckExportTarget", {keep_painting_when_hidden=1, keep_submitting_when_offscreen=1})`를 부릅니다.
   - 미디어가 바뀌었다는 보고가 오면 `Retarget`, 덱 연결이 끊기거나 탭을 닫을 때 `Stop`을 부릅니다.
   - `OnVideoFrame`은 캡처 스레드에서 실행됩니다. 하는 일:
     - `CVPixelBufferCreateWithIOSurface`로 감쌉니다.
     - lease를 `CVBufferSetAttachment`(ShouldNotPropagate)로 붙입니다. 래퍼 객체의 dealloc에서 `CefRefPtr`를 놓습니다.
     - 이렇게 하면 픽셀 버퍼를 쥔 쪽(덱, Master, Syphon, Metal 커맨드 버퍼)이 모두 놓을 때 버퍼가 풀로 돌아갑니다.
     - 결과적으로 지금 감수하는 zero-copy 찢어짐 위험이 사라집니다(`APP: Sources/WebBrowser/CEF/VJDeckCEFMirrorClient.mm:114-135`의 주석 참고).
   - 풀은 버퍼 약 10장입니다. 탭마다 최신 프레임 1–2장만 쥐도록 합니다.
   - 끝내는 상태(`FRAME_GONE`, `STOPPED`, `CAPTURE_FAILED`)를 받으면 저장소에서 그 내보내기를 지웁니다. `CAPTURE_FAILED`, 또는 `FRAME_GONE`인데 탭이 아직 연결돼 있고 트래커가 같은 대상을 보고하면 새로 시작합니다(연결 오류 뒤 재연결된 경우).
   - 다시 시작하는 시점은 `OnFrameAttached(reattached=true)` 뒤나 트래커의 다음 보고 때입니다. `OnFrameDetached` 안에서는 시작하지 않습니다. 프레임이 이미 무효화됐다면(메인 프레임 교체 등) `nullptr`이 돌아오고 상태 알림도 없습니다. 시작되더라도 연결 해제로 곧바로 `FRAME_GONE`을 받을 수 있습니다.
   - 앱 종료 때는 모든 내보내기를 `Stop()`하고, 마지막 상태가 다 오고 lease를 다 놓은 뒤에 `CefShutdown()`을 부릅니다(3절 수명).
2. **프레임 저장소** (`WebBrowserCaptureService.swift`의 `WebBrowserSharedFrameStore`)
   - 메인 스레드가 아닌 곳에서 쓰므로 잠금이 필요합니다.
   - 지금은 프레임이 메인 스레드 펌프 안에서 옵니다(`APP: Sources/WebBrowser/CEF/VJDeckCEFRuntime.mm:103-110`, 30 Hz heartbeat). 새 경로는 이 펌프를 거치지 않습니다.
3. **텍스처 형식**
   - BGRA이므로 지금의 Metal 경로(`APP: Sources/Rendering/MetalRenderer.swift:169-205`)를 그대로 씁니다.
   - NV12로 바꾸려면 기존 NV12 경로(`MetalRenderer.swift:212-250`)를 쓸 수 있습니다. 다만 `yuvToRGBFragment`(`APP: Sources/Rendering/MetalShaders.metal:86-102`)에 limited range(16–235) 확장이 없습니다. 캡처러 NV12는 limited range BT.709이므로 range와 행렬을 먼저 처리해야 합니다.
   - 대역폭은 1080p60 BGRA가 약 0.5 GB/s로 문제없다고 보고 1단계는 BGRA로 갑니다.
4. **JS 트래커 단순화**
   - `Output.js`의 미러 창, WebGL blit, rAF 루프를 영상 경로에서 제거합니다.
     - rVFC는 재생 범위 강제용으로만 남깁니다. blit을 하지 않으므로 비용이 작고, 미러 측정에서 프레임 손실의 원인은 blit이었습니다.
   - `CORS.js`와 네이티브 CORS 프록시(`VJDeckCEFCORSMediaProxy.mm`)를 영상 경로에서 제거합니다. WebGL 오염(taint) 때문에만 있던 것입니다.
   - `Report.js`의 크기는 엔진이 알려 준 자연 크기를 씁니다.
   - 요소를 고르면 `window.__vjdeckExportTarget`에 넣고, 바뀔 때 보고합니다(요소 교체, `loadedmetadata`, `emptied`).
5. **미러 팝업 제거 범위**
   - 영상은 미러를 쓰지 않습니다.
   - **Canvas 모드와 소스 미리보기 아틀라스는 당분간 미러에 남습니다.**
   - 아틀라스는 나중에 후보마다 작은 내보내기 N개(`max_width=264`, `min_frame_interval_us=33333`)로 옮길 수 있습니다.
   - 그때까지 `disable-popup-blocking`과 `VJDeckMirrorClient`는 남습니다.
6. **탭 가시성 규칙** (`WebBrowserTabHostView.swift:189-196`): `keep_painting_when_hidden`으로 대체할 수 있는지 실측 후 정합니다.

## 7. 위험 요소

1. **Display 의존.** 캡처는 페이지 surface를 집계하는 Display가 있어야 일어납니다.
   - windowed 탭의 NSView를 숨기고 `kHiddenButPainting`으로 두었을 때 `HasOwnCompositor`가 실제로 그리는지는 실측해야 합니다.
   - 창을 최소화했거나 다른 Space에 있을 때도 실측해야 합니다.
   - 안 되면 연결된 탭을 숨기지 않는 지금 규칙을 유지합니다.
2. **캡처 주기가 Display 주사율에 묶입니다.** Display 주사율은 상한일 뿐입니다. 영상 제출 단계(같은 프레임, ACK 대기)에서도 프레임이 빠질 수 있습니다(2.2). 60 Hz 화면에서 60 fps 영상은 위상이 맞아야 합니다. 영상 제출과 Display가 같은 BeginFrame 소스를 쓰므로 맞을 것으로 봅니다. 확인이 필요합니다.
3. **화면 밖 영상의 BeginFrame 감속.** 2.5의 undrawn 감속 문제입니다. 캡처가 빠질 때만 생깁니다.
4. **요소와 플레이어 교체.** 새 로드마다 FrameSinkId가 바뀝니다. 트래커가 재지정을 놓치면 덱이 멈춥니다.
   - 같은 문서 안 이동(SPA)에서 트래커를 다시 주입하지 않는 기존 문제도 그대로 남습니다.
5. **풀 고갈.** 앱이 버퍼를 다 쥐면 새 프레임이 버려집니다. 이 드롭은 capture counter에 드러나지 않습니다.
6. **색.** BGRA sRGB 8bit이므로 HDR은 잘립니다. NV12로 가려면 앱 셰이더를 먼저 고쳐야 합니다.
7. **보안.**
   - 렌더러는 믿지 않으므로 FrameSinkId를 검증합니다. 막는 범위는 다른 렌더러 프로세스까지입니다. 같은 프로세스의 다른 싱크는 잔여 위험으로 받아들였습니다(2.6).
   - 표현식은 main world에서 평가하므로 페이지가 목표 변수를 바꿀 수 있습니다. 그래도 그 프레임 문서의 HTMLVideoElement만 받으므로 다른 내용이 새지는 않습니다. 나중에 isolated world로 옮길 수 있습니다.
8. **대상이 아닌 콘텐츠.**
   - 보호된 콘텐츠(EME)는 캡처 결과가 검게 나올 것으로 예상합니다(소스 미확인, 실측 필요).
   - WebCodecs + canvas로 그리는 플레이어와 Canvas 모드는 대상이 아닙니다.
   - MediaStream(WebRTC) 플레이어는 `GetSurfaceId`를 지원하지만 force-submit 플래그는 무시합니다(5절 한계).
9. **추가 GPU 비용.** 캡처 중인 영상은 overlay로 올리거나 병합할 수 없어서, 브라우저 창 합성에도 패스가 하나 늘어납니다. 내보내기마다 GPU 패스가 2개씩 듭니다. 측정이 필요합니다.
10. **유지보수.**
    - Chromium 패치는 WMPI의 force-submit 계산 두 곳에 걸려 있습니다. 릴리스마다 충돌할 수 있지만 작습니다.
    - experimental API라서 CEF가 번역기나 해시 규칙을 바꾸면 따라가야 합니다.
11. **초안 품질.** 해소됨. 첫 빌드에 컴파일 오류 없이 빌드됐고, 번역기도 `CefAcceleratedPaintInfo` 인자를 받는 client 메서드를 그대로 처리했습니다.
12. **Skia 백엔드.** Chromium 160 macOS에서 쓰는 백엔드(Graphite 또는 Ganesh)에서 `BlitRequest`와 mappable SI 경로가 그대로 도는지는 실측해야 합니다. CEF OSR 공유 텍스처가 같은 경로라서 위험은 낮다고 봅니다.

## 8. A1이 막힐 때의 대안 (질문 7)

소스상으로는 막히는 곳을 찾지 못했습니다. 실측에서 막힐 수 있는 지점과 대안은 이렇습니다.

| 막히는 지점 | 대안 |
|---|---|
| 숨긴 windowed 탭에서 Display가 그리지 않음 | 연결된 탭은 숨기지 않는 지금 규칙 유지, 또는 해당 탭만 OSR(windowless)로 열기 |
| 캡처 주기나 지연이 목표에 못 미침(Display 묶임, GPU 완료 대기) | **A2**: VideoFrameSubmitter가 넘기는 SharedImage의 IOSurface(디코더 출력 NV12)를 GPU 프로세스에서 찾아 브라우저로 바로 보내기. 복사 0회, 영상 제출과 같은 시점. 대신 viz/gpu 패치가 커지고(TransferableResource → SharedImage → IOSurface 조회 + 새 mojom), 앱이 YUV와 색공간을 직접 처리해야 함 |
| GPU 비용 | NV12 출력(blit 대역폭 절반) 또는 A2 |
| 요소 식별 | PiP 가로채기(패치 없음, 부작용 있음)는 최후 수단 |

## 9. 검증 계획

1. **빌드**
   - 개발 빌드가 끝나면 두 패치를 적용합니다.
   - `cef_create_projects.sh`로 번역과 패치 적용을 하고, `scripts/build.sh dev`로 증분 빌드합니다.
2. **cefclient 단위 확인**
   - 테스트 메뉴에서 `document.querySelector('video')`를 내보냅니다.
   - 로그에 남길 것: 프레임 간격, `OnVideoExportStatus` 순서, `capture_counter`
     - counter의 빈 번호는 캡처 단계 드롭의 일부만 보여 줍니다. 연속성 판단에는 쓰지 않습니다(2.4).
   - 확인할 경우:
     - 일시정지 후 `RequestRefresh`, 해상도 전환(적응형 스트리밍)
     - 같은 요소의 `src` 교체 → `Retarget`: 화면 밖에서도 계속 오는지(force-submit 유지)
     - 같은 요소를 내보내기 2개로 동시에 잡고 하나만 `Stop`
     - `Retarget` 실패(`NO_SURFACE`) 뒤 이전 영상이 오지 않는지
     - 상태 알림 뒤 이전 대상 프레임이 오지 않는지, `Stop` 뒤 프레임이 0인지
     - 렌더러 응답 전 `Stop`, 프레임 콜백 도중 `Stop`
     - 다른 스레드에서 `StartVideoExport(A)` 직후 UI 스레드에서 `Retarget(B)` → 최종 대상이 B인지
     - CEF 프레임 연결이 복구 가능한 오류로 끊길 때 `FRAME_GONE`을 받는지, 재연결 뒤 새 내보내기가 정상인지(오류를 일으키는 방법은 따로 찾아야 함)
     - 5차 리뷰가 우선 확인을 권한 경합: 재연결 직전 `Retarget`, 소비자 전환 중 연결 해제, `Stop()`과 연결 해제가 겹칠 때 마지막 상태가 한 번만 오는지
     - 렌더러가 응답하지 않는 상태(무한 루프 표현식)에서 `STOPPED`를 받은 뒤, 내보내기와 핸들러가 실제로 해제되는지
     - BFCache에서 돌아온 페이지에서, 새 내보내기 없이 force-submit이 꺼져 있는지
     - 스크롤로 화면 밖(Chromium 패치 유/무), 창 숨김과 최소화
     - cross-origin 영상, OOPIF 영상(YouTube 임베드), 같은 출처 iframe의 video를 가리킨 표현식(`INVALID_TARGET` 예상)
     - 상위 문서 이동(BFCache) 시 하위 프레임 내보내기 종료
     - EME(검은 화면 예상)
3. **VJDeck 통합 후 하네스 측정**
   - 기존 1080p60 프레임 번호 영상 하네스를 씁니다: 격리 사본, 로컬 http 페이지, 덱 창과 브라우저 창을 한 SCK 스트림으로, 회차당 40초 이하.
   - 덱의 1-step 비율을 비교합니다.

   | 비교 대상 | 1-step |
   |---|---|
   | 브라우저 창 자체 | 83% |
   | 현재 방식 | 40–46% |
   | captureStream | 63% |
   | **목표** | **≥ 80%** |

   - 함께 볼 것: 핸들러가 받은 프레임 수/s, `reference_time` 대비 도착 지연, 메인 스레드 시간, GPU 시간. GPU 클럭 변동을 고려해 같은 세션 안에서 A/B로 비교합니다.
   - 30fps 영상, 4K60, 탭 2개 → 덱 2개도 측정합니다.
4. **회귀 확인**: 샌드박스 deny 로그, 탭 닫기, 앱 종료(모든 마지막 상태 수신 후 `CefShutdown`), GPU 프로세스 강제 종료 시 `CAPTURE_FAILED` 후 앱의 재시작을 확인합니다.

## 10. 진행 기록

1. 개발 빌드 완료 → 단계 0(무패치 빌드의 OBS CEF 동등성) 통과
2. 패치 적용 스크립트 작성 → 두 패치 적용 → 증분 빌드 10분 14초, 컴파일 오류 0
3. API는 설계 그대로 확정했습니다(BGRA 출력, NV12·색공간·`reference_time`은 노출하지 않음).
4. VJDeck 통합(6절) → 하네스 측정 → 앱 쪽 Codex 리뷰 5회. 리뷰 중에 CEF 패치를 고칠 일은 없었습니다.
5. 남은 일: 배포용 빌드(`scripts/build.sh official`)와 Releases 업로드

## 11. 검증 결과 (2026-12-20, 개발 빌드)

- cefclient 단위 확인은 따로 하지 않고 VJDeck 연동 하네스로 확인했습니다(9절 3항 방식).
- 덱 1-step 비율(1080p60 프레임 번호 영상, 같은 세션 비교)

  | 경로 | 1-step |
  |---|---|
  | 엔진 내보내기(A1) | 98.6–100% |
  | 기존 미러 | 74–87% |

- 내보내기는 10초에 600/600 프레임을 받았습니다. 앱과 헬퍼 프로세스 CPU 합은 미러 경로보다 약 20%p 낮았습니다.
- Master 출력 99.2–99.7%, Syphon 96.8–99.2%. 한 탭에서 동시에 앱이 잡고 있는 프레임은 최대 6개(풀 11개)였습니다.
- 통과한 경우: 화면 밖, 창 숨김·최소화, 일시정지 후 `RequestRefresh`, `src` 교체 → `Retarget`, 요소 교체, 앱 종료(마지막 상태 수신 뒤 `CefShutdown`).
- 확인한 Chromium 동작: 내용이 그대로일 때 `RequestRefresh`는 마지막 프레임을 같은 IOSurface로 다시 보냅니다. 앱은 이것으로 "새 내용 없음"을 판별합니다.
- 한계: `display:none`인 영상은 compositor 프레임이 멈춰 내보내기 프레임도 오지 않습니다. 앱은 이때 미러로 넘어갑니다.
  - 후속: [`design-video-export-only.md`](design-video-export-only.md)에서 `display:none` 등 숨김 영상과 same-origin iframe 영상을 엔진에서 해결했습니다.
- 9절 목록 중 따로 확인하지 않은 것: EME, OOPIF, GPU 프로세스 강제 종료, 4K60, BFCache 복귀, 같은 요소 이중 내보내기.
