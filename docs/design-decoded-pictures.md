# 설계: 디코더 그림을 그대로 내보내기 (A2)

패치: `patches/cef/0003-decoded-pictures.patch`, `patches/chromium/vjdeck_decoded_pictures.patch`

## 무엇을 하나

A1은 영상 프레임마다 viz가 RGB 복사본(BGRA IOSurface)을 만들어 넘긴다. A2는 영상 표면에 디코더 그림
하나밖에 없으면 그 그림의 NV12 IOSurface를 그대로 넘긴다. 복사도 색 변환도 하지 않는다.

`cef_video_export_settings_t.allow_decoded_pictures = 1`로 켠다. 기본은 꺼짐이고, 끄면 A1과 같다.

## 흐름

1. `FrameSinkVideoCapturerImpl::MaybeCaptureDecodedPicture`가 복사 요청을 내기 전에 대상 표면을 본다.
2. `Surface::GetDecodedVideoPicture`가 조건을 확인한다: 렌더 패스 하나, 불투명한 비디오 쿼드 하나, 자르기·회전·
   확대 없음, NV12, BT.709(`BT709_APPLE`, video range), DRM 아님.
3. `CompositorFrameSinkSupport::AcquireDecodedPicture`가 리소스 참조를 잡는다. 참조가 있는 동안 디코더는 그림을
   다시 쓰지 못한다.
4. GPU 스레드에서 sync token을 기다린 뒤 SharedImage의 IOSurface를 찾는다. 디코더 그림은 `CompoundImageBacking`에
   싸여 있고 IOSurface는 첫 원소다.
5. 기존 mojom(`GpuMemoryBufferHandle`)으로 넘긴다. 앱이 lease를 놓으면 참조를 푼다.

조건에 맞지 않는 프레임은 프레임마다 A1로 돌아간다(10비트, HDR, BT.601, 회전, 4K 초과 축소). IOSurface를 찾지
못한 대상은 대상이 바뀔 때까지 A1을 쓴다.

## 알아 둘 것

- **화면에 없는 영상:** 복사 요청이 없으면 viz가 그 표면을 "그려지지 않음"으로 보고 4 fps쯤으로 늦춘다. 그래서
  그림을 가져갈 때 `Surface::MarkAsDrawn`을 부른다.
- **렌더 패스 합치기:** 캡처 중인 표면은 원래 별도 RGB 패스로 그린다. 직전 캡처가 그림을 그대로 가져갔으면 그럴
  필요가 없어 `SurfaceAggregator`가 다시 합친다. 브라우저 창 쪽 GPU 작업도 줄어든다. 복사할 때는 Chromium 규칙
  그대로다.
- **색:** 색 관리가 없다. 브라우저 창과 맞추려면 앱이 감마 1.961로 풀어 sRGB로 다시 써야 한다. 색 규격을 하나로
  제한한 이유다.
- **형식:** `CefAcceleratedPaintInfo::format`은 여전히 BGRA다. 앱은 IOSurface의 픽셀 형식을 봐야 하고, 한 내보내기
  안에서도 프레임마다 바뀔 수 있다.
- 페이지를 옮길 때 가끔 `ProduceOverlay ... non-existent mailbox` 로그가 남는다. A1 빌드에도 있는 Chromium의
  동작이다.

## 측정 (M5, H.264 영상 하나, 브라우저 창 보임)

| | A1 GPU 대역폭 | A2 GPU 대역폭 | A1 GPU 전력 | A2 GPU 전력 |
|---|---|---|---|---|
| 1080p60 | 5.45 GB/s | 3.61 GB/s | 306 mW | 173 mW |
| 4K60 | 12.07 GB/s | 5.39 GB/s | 901 mW | 239 mW |
| 4K60, 요소 숨김 | 8.33 GB/s | 4.44 GB/s | 747 mW | 205 mW |
| 4K60 일시정지 | 5.15 GB/s | 3.64 GB/s | 120 mW | 120 mW |

A2 값에는 앱이 색을 맞추는 비용이 들어 있다.
