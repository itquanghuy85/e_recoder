# Changelog

## [2026-12-26] Giữ màn hình sáng khi phát video

- `lib/core/screen_awake.dart` + lệnh native `keepScreenOn` (cờ `FLAG_KEEP_SCREEN_ON`, không cần quyền): sáng khi đang phát ở màn xem video, màn kết quả, trình sửa (kể cả toàn màn hình); tạm dừng, hết video hoặc thoát thì theo giờ tắt của máy.
- `TEST_VERIFIED`: `test/screen_awake_test.dart`; Flutter 641, Kotlin 184 đạt. `RUNTIME_VERIFIED` (CPH2237): khoá giữ sáng của hệ thống có khi phát, mất khi tạm dừng/hết video/thoát ở màn xem video; có khi phát và mất khi thoát ở trình sửa.
- `RUNTIME_VERIFIED` (Z Fold, bản 1.2.4+8, màn xem video): khoá giữ sáng còn sau 50 giây phát không chạm (máy đặt tắt sau 30 giây), mất khi thoát. Máy đang bật "luôn sáng khi cắm sạc" nên chưa thấy tận mắt khi rút cáp.
- `NOT RUN`: màn kết quả và toàn màn hình (dùng chung bộ điều khiển với trình sửa) chưa bấm riêng trên máy.

## [2026-11-14] Kéo dòng thời gian khi đang phát, đọc chữ thành giọng, thiết lập xuất của tôi, xem trước chuyển cảnh

- **Kéo dòng thời gian khi đang phát (người dùng báo):** trước đây phải dừng video mới kéo được vì trình phát liên tục kéo đầu phát về chỗ đang phát. Giờ chạm kéo là tạm dừng, nhả tay thì phát tiếp từ chỗ mới. Test `test/timeline_scrub_test.dart`.
- **Đọc chữ thành giọng (học từ CapCut):** tab Âm thanh có nút "Đọc chữ thành giọng": nhập/sửa nội dung (tự điền chữ đang chọn hoặc phụ đề đang hiện), chọn Tiếng Việt/English, tốc độ Chậm/Vừa/Nhanh. Dùng bộ đọc có sẵn của máy (`SpeechSynth.kt`, không thêm thư viện), tạo file WAV và đặt thành một đoạn lồng tiếng tại đầu phát: một bước hoàn tác, chỉnh âm lượng/hiệu ứng giọng, nhạc tự hạ; xem trước và xuất dùng cùng file. Máy không có bộ đọc hoặc thiếu giọng thì báo cách sửa. Manifest khai báo `TTS_SERVICE` (Android 11+). Test `test/speech_test.dart`.
- **Thiết lập xuất của tôi (P2):** trong bảng Xuất, mục "Của tôi": lưu chất lượng, MP4/GIF, giới hạn dung lượng và tỉ lệ khung hiện tại dưới một cái tên; nhấn để áp dụng; nhấn giữ để đặt mặc định (tự chọn khi mở bảng Xuất), đổi tên, nhân bản, xoá. Lưu riêng ở khoá `export.myPresets`, 5 mẫu cũ giữ nguyên; dữ liệu hỏng/lạ thì bỏ qua. Test `test/my_presets_test.dart` (gồm planner không vượt `maxVideoBitrate`).
- **Xem trước chuyển cảnh (P2):** mỗi lựa chọn chuyển cảnh là một hình động 0,6 s dựng từ hai khung hình quanh chỗ cắt của chính video (`frameAt` mới), vẽ bằng đúng hàm `transitionedPicture` của khung xem trước (cùng công thức với `TransitionEffect.kt`). Không đọc được khung thì hiện tên như cũ. Tắt hoạt ảnh của máy thì hình đứng yên. Test `test/transition_preview_test.dart`.
- **Lỗi A (tiếp):** sự kiện "đã lưu" đã giao trực tiếp cho Flutter thì không giữ lại để phát lại (tránh mở màn kết quả lần hai khi activity bị dựng lại); phát lại khi nghe lại thì lấy đúng một lần. Test Kotlin `RecorderBusSavedTest`. Thêm log có cấu trúc `esr.saved`, `esr.notice`, `esr.openSaved`, `esr.autoMarks`.
- **Lỗi B (tiếp):** dự án quay sạch + tự động ghi `autoHeard` (số lần chạm nghe được). Mở trình sửa mà không có dấu nào thì báo "Lúc quay không nghe được lần chạm nào…" hoặc "Đã nghe N lần chạm nhưng chưa đặt được dấu…" kèm nút **Tìm thao tác lại**; tab Tự động cũng hiện dòng này. Dự án cũ không có khoá này nên không đổi.
- **Không làm:** "xoá từ đệm (ừm, à)" kiểu CapCut — mốc thời gian từng từ trong phụ đề hiện là ước lượng (bộ nhận giọng chỉ cho thời gian cả câu), cắt theo đó sẽ cắt lẹm lời thật.
- **Lỗi A — nguyên nhân gốc (đã xác nhận trên máy):** `MediaRepo.list` hỏi cột `frame_rate` (không phải cột công khai của MediaStore; Samsung có, ColorOS/Android 13 không). Trên Oppo cả câu truy vấn bị từ chối ("Invalid column frame_rate") → thư viện app rỗng, `_openSaved` chết vì lỗi không bắt → không màn kết quả, không thông báo. Sửa: thử có cột, máy không có thì truy vấn lại bằng cột chuẩn (fps = 0, chưa biết); `_openSaved` bắt lỗi từng lần thử và cuối cùng luôn báo "đã lưu, thư viện đang cập nhật". `async()` native trả lời cả khi gặp `Error` (trước chỉ bắt `Exception`, Dart có thể chờ mãi).
- **Nhật ký chẩn đoán đọc được trên ColorOS:** `DiagLog` ghi `files/diag.log` (≤256 KB) mọi bước service → bus → kênh → Dart → màn hình, từng lần chạm nghe được, thời gian/hàng đợi các lệnh native chậm. Đọc: `adb shell run-as com.huluca.escreenrecorder cat files/diag.log` (bản debug). Không chứa nội dung người dùng.
- **Lỗi B — tìm vị trí chạm nhanh:** `TouchScan.locate` đọc từng khung bằng `MediaMetadataRetriever` (mỗi khung giải mã lại từ khung khoá): 4 lần chạm mất 91 s, dễ hỏng giữa chừng trên video dài (các chạm sau đó không có vị trí — khớp báo lỗi "chỉ 10–20 s đầu có dấu"). Nay `LumaDecoder` giải mã một lượt mỗi cửa sổ quanh lần chạm, lấy độ sáng từ mặt phẳng Y: ~8 s cho 4 chạm, 8 chạm trong video 2 phút đều có vị trí. Giữ đường cũ làm dự phòng. Test `TouchLocateWindowTest`.
- **Trình sửa chờ dấu tự động:** mở video khi dấu tự động còn đang dựng thì trình sửa hiện "Đang đặt dấu tự động…" và chờ, không mở bản nháp rỗng rồi bị ghi đè.
- **Xem trước chuyển cảnh:** trong lúc đọc khung hình, giữ chỗ bằng thanh tiến trình (trước đó tên → ô hình nhảy chỗ, chạm có thể trúng lựa chọn khác — phát hiện khi chạy trên máy).
- **Thiết bị (Oppo CPH2325 + CPH2203, Android 13):** `clean_auto_marks` ĐẠT trên cả hai máy (4/4 chạm có vị trí đúng phím); `clean_auto_long` ĐẠT (8 chạm tới giây 109, 8 dấu); dừng từ thông báo khi app ở nền ĐẠT 3/3 trên CPH2203 (`rec_start_background.yaml` + `scripts/qa/notif_stop.sh`, thêm 1 lần tay trên CPH2325); `e19_new_tools` ĐẠT (đọc chữ thành giọng, chuyển cảnh có hình, lưu thiết lập xuất). Galaxy S25 không có mặt — chưa chạy lại trên S25.
- **Kiểm tra:** `flutter analyze` sạch; `flutter test` 485/485; `:app:testDebugUnitTest` BUILD SUCCESSFUL.

## [2026-11-13] Quay xong không mất video, quay sạch luôn có dấu, duyệt dấu tự động

- **Lưu vào thư viện (lỗi A):** sự kiện `saved` không còn thất lạc khi Flutter không gắn listener. `RecorderBus` giữ bản lưu gần nhất 15 phút, phát lại khi `EventChannel` nghe lại, và có `takeLastSaved` để Dart lấy đúng một lần (không mở màn kết quả hai lần). `RecorderController` gọi `takeLastSaved` lúc khởi tạo, bỏ qua sự kiện trùng URI.
- **MediaStore:** `MediaRepo.save` kiểm tra `IS_PENDING` đã về 0 và dòng đã có dữ liệu; nếu chưa (máy chậm, thẻ chậm) thì **giữ file** và trả `indexed: false` thay vì xoá bản ghi tốt. App báo "đã lưu, thư viện đang cập nhật" kèm nút mở Thư viện.
- **Thư viện tự làm mới:** `LibraryScreen` nghe vòng đời app, làm mới khi quay lại app (chống dội 2 s). `_openSaved` chờ theo backoff ~14 s thay vì 3,2 s, không còn im lặng khi hết thời gian.
- **Quay sạch + tự động (lỗi B):** app xin quyền "Hiện trên ứng dụng khác" **trước khi quay** (thiếu thì trả `needsOverlay`), vì cửa sổ nghe chạm cần quyền đó. Quay xong luôn tạo dự án, kể cả 0 chạm.
- **Không mất lần chạm:** mỗi lần chạm nghe được đều có dấu; chỗ không xác định được thì đặt ở vị trí gần nhất đã biết (trong 4 s) hoặc giữa khung, không còn biến thành chú thích thay cho dấu.
- **Cấu hình cũ:** profile "Hướng dẫn" lưu từ bản trước (có khoá `marker.touchSource`, chế độ sạch) được nâng lên `TouchSource.auto` một lần; lựa chọn "Không đánh dấu" cố ý vẫn giữ nguyên.
- **Duyệt dấu tự động (P1 editor):** panel "Dấu tự động" trong tab Tự động liệt kê từng dấu (thời gian, kiểu, "vị trí ước lượng"), bật/tắt từng dấu (một bước hoàn tác), "Tìm lại vị trí" cho dấu ước lượng, "Xoá dấu ước lượng", "Bật lại tất cả", "Hoàn tác lần tự dựng". `MarkerItem` có thêm `source` / `estimated` / `touchMs` (không có trong dự án cũ thì đọc là dấu tay, vị trí chính xác).
- **Cắt khoảng lặng (P1 editor):** panel "Cắt khoảng lặng" trong tab Cắt: tìm quãng màn hình không đổi, xem danh sách kèm thời lượng, chọn/bỏ từng quãng, chỉnh ngưỡng ngắn nhất (0,5–3 s), giữ 0,2 s ở hai đầu để không mất chữ, và tốc độ phần giữ lại (1×–8×). Chỉ cắt phần còn trong bản dựng, không đụng ảnh dừng/đoạn đen, không đổi tốc độ đã đặt trước đó; tất cả là **một bước hoàn tác**. Hỏi lại khi kết quả dưới 1 s hoặc bỏ trên 80% thời lượng. `AutoDirector.cutRanges` thuần, có test.
- **Lịch sử chỉnh sửa (P2 editor):** mỗi bước ghi lại loại thao tác (`EditAction`), nút "Lịch sử" cạnh Hoàn tác/Làm lại mở danh sách mới nhất trước, chạm một bước để quay lại đúng đó; mục "Đã hoàn tác" cho làm lại bước gần nhất. Nhãn tiếng Việt/Anh cho từng loại (tự dựng, duyệt dấu, cắt khoảng lặng, dấu, phụ đề, clip, chữ/hình, màu/khung, âm thanh, mẫu).
- **Kiểm tra:** `flutter analyze` sạch; `flutter test` 462/462; `:app:testDebugUnitTest` BUILD SUCCESSFUL; `flutter build apk --release` thành công. **Chưa chạy Maestro trên máy thật** trong đợt này.


## [2026-11-02] Test thật Game 60 fps và Quay thường 1080p trên S25
- Game: flow `preset_game_landscape.yaml` PASS, quay menu Liên Quân 45,21 s ở 3120×1440, 60 fps, âm thanh máy, xuất ngay. Bản gốc 138.006.274 B / 24,29 Mbps; bản xuất 54.242.430 B / 9,40 Mbps, giữ 60 fps và 2.873 khung. Bản xuất tính bitrate theo 30 fps nên thấp hơn bản gốc ~2,6 lần.
- Phát hiện điều kiện Game: phải mở game ở chế độ ngang trước khi bắt đầu quay. Quay từ màn dọc rồi mở game ngang cho ra video 1440×3120 gần như đen (`game2_raw.mp4`).
- Game dấu: project 0 marker/0 zoom; chấm nổi ở góc trên trái tự ẩn, flow chạm 2%,60% trượt nên chưa verify được dấu. Màn kết quả ngang vẫn tràn 34 px, không có `result_preview`; "Xuất ngay" vẫn thành công.
- Quay thường: preset 1080p / 30 fps / Cân bằng / không âm thanh / tắt thanh nổi, quay Settings 34,09 s, xuất ngay. Bản gốc 14.354.287 B / 3,37 Mbps / không track audio; bản xuất 15.874.763 B / 3,50 Mbps + AAC 44,1 kHz im lặng. Project 0 marker/0 text/0 zoom; khung 2/10/20/30 s khớp nhau, không dấu.
- Cập nhật `docs/RECORDING_PRESETS.md` mục 2.2, 2.3, 4.2, 4.3 và mục 5 (items 18–23); thêm flow `maestro/preset_plain.yaml`.
- Chỉ sửa tài liệu và flow test, không sửa code ứng dụng.

## [2026-11-01] Bảng thông số quay chuẩn và test thật chế độ Hướng dẫn trên S25
- Thêm `docs/RECORDING_PRESETS.md`: thông số cụ thể cho 3 chế độ (Hướng dẫn / Game / Quay thường), 6 bộ preset, nơi chỉnh trên UI, mã nguồn từng số, và mục giới hạn.
- Test Hướng dẫn 1080p trên S25: quay Settings 57 s, 5 dấu số, xuất ngay không mở trình sửa. Bản gốc 1080×2340 / 57,29 s / 4,92 Mbps; bản xuất 1080×2340 / 58,79 s / 3,92 Mbps. Dấu 3 (gạt công tắc) giữ đủ hold 1,5 s + zoom 2,5 s; các tap đổi màn bị cắt hold về 0.
- Phát hiện: bản quay gốc không có dấu (chỉ render khi xuất); export giữ VFR nguồn chứ không ép 30 fps; màn kết quả khi quay ngang tràn 34 px và không có `result_preview`.
- Game mới có bản quay gốc 3120×1440 / ~60,4 fps / ~12,1 Mbps (menu tĩnh); bản xuất và Quay thường chưa chạy vì S25 mất kết nối Wi-Fi. Không ghi ĐẠT cho hai mục này.

## [2026-11-01] Vuốt mở rộng vùng làm việc, hướng dẫn thiết lập, báo "chỉ có trên Android"
- Dấu: lần bấm làm đổi màn gần như ngay thì dấu (và ảnh dừng hình) được lấy sớm hơn lần chạm tối đa 0,45 s để dấu mờ hết trước khi màn mới hiện. Kiểm trên S25.
- Màn sửa: vuốt xuống trên khung xem trước / thanh phát / timeline: gập công cụ, vuốt nữa: toàn màn hình; vuốt lên thu lại từng bước. Không đè lên kéo timeline, kéo dấu, chụm phóng. Có dòng nhắc 3 lần đầu. Sửa lỗi dòng nhắc làm khung xem trước co về 0 khi ẩn.
- Cài đặt: mục "Hướng dẫn thiết lập" (Android): từng quyền / chế độ nhà phát triển có trạng thái, "Bạn được gì", "Cách bật", nút mở đúng chỗ và ảnh thật. Màn Quay có thẻ "Còn N bước thiết lập".
- iPhone: mọi tính năng chỉ có trên Android hiện nhãn Android và bảng giải thích; màn "Trên iPhone" liệt kê làm được gì / chỉ có trên Android.
- Flutter test, analyze sạch; flow Maestro `ux_swipe_guide` PASS trên S25. Chi tiết: `docs/PLAN_CHE_DO_QUAY.md`, mục "Đợt 3".

## [2026-11-01] Cài lên iPhone thật qua Mac (SSH)
- Cài và mở thành công bản release (1.2.0, build 3) từ main `43d835f` lên iPhone "Huy 18PRM (2)", ký bằng team "Huy Bui". Chưa kiểm giao diện từng màn. Repo không đổi cấu hình ký. Chi tiết và lưu ý: `docs/IOS_BUILD_TEST_REPORT.md`, mục 9.

## [2026-11-01] Dấu không lan sang màn sau, zoom 300% đúng tâm, bỏ "Bước N" khi tắt đánh số
- Dò màn hình đổi theo ô (12×24) thay vì theo điểm ảnh: trang trắng sang trang trắng khác chữ cũng dò ra, nên dấu mờ trước khi màn mới hiện. Test Kotlin `changedBlocks`.
- Bỏ các chạm lúc thao tác Dừng quay (chạm khi app ở phía trước, và chạm dẫn app về phía trước).
- Tắt "Đánh số các bước": không còn dấu số và chữ "Bước N". Nhãn đổi thành "Đánh số các bước".
- Zoom tự động: mỗi lần chạm một zoom riêng, tâm đúng điểm chạm, mức phóng tới 300% (trước đây gộp và lấy trung điểm).
- Thanh "Thời gian hiện dấu" và "Mức phóng" nằm trong các chế độ Hướng dẫn / Game; tốc độ phóng và giữ thêm trong "Thêm tuỳ chọn". Nút "Bắt đầu quay" ghim ở đáy màn Quay.
- Flutter 397/397, analyze sạch, Kotlin đạt. Chưa chạy lại trên S25 (không kết nối). Chi tiết: `docs/PLAN_CHE_DO_QUAY.md`, mục "Đợt 2".

## [2026-11-01] Cài đặt theo từng chế độ quay
- Màn Quay, từ trên xuống: thanh chọn chế độ `[Hướng dẫn | Game | Quay thường]` → lựa chọn chính của chế độ → nút "Bắt đầu quay" → "Thêm tuỳ chọn" (riêng theo chế độ).
- Mỗi chế độ nhớ cài đặt riêng (`purpose.profile.<chế độ>`). Khoá cũ giữ nguyên tên; người dùng cũ giữ cài đặt và mặc định ở "Hướng dẫn".
- Hướng dẫn có "Dấu bấm": Tự động sau khi quay / Bấm tay khi quay / Không dấu.
- Bỏ: màn chọn mục đích lúc mới cài, trang Dấu trong Cài đặt, thẻ cài đặt / "Nâng cao" / "Đổi mục đích", thông báo "Đã lưu… Xem" (luôn mở màn kết quả).
- Cài đặt thêm "Đưa các chế độ quay về mặc định".
- Test: `purpose_test` viết lại; Flutter 394/394, analyze sạch. Maestro mới: `ux_modes_record` PASS (video Game 1440×3120, Hướng dẫn 720×1560). Hồi quy 19/19 flow PASS. Kịch bản cập nhật theo giao diện mới; 7 flow chỉ kiểm giao diện đã bỏ được xoá. Chi tiết: `docs/PLAN_CHE_DO_QUAY.md`.

## [2026-10-31] Dấu trong bản dựng tự động: không lan sang màn mới, mỗi lúc một dấu
- `TouchScan.locate` (Kotlin) trả thêm `changeMs`: lúc màn hình đổi hẳn sau lần bấm (đổi từ 20% hình, dò tới lần bấm kế, tối đa 3 s). Có test `changedShare`.
- `AutoDirector.tapHoldMs`: dấu mờ xong trước khi màn hình đổi và trước khi dấu kế hiện; dừng hình vẫn giữ dấu hiện đủ.
- `TouchClassifier`: hai lần chạm cách nhau dưới 0,3 s chỉ giữ một dấu, bất kể vị trí (trước đây 0,25 s và phải gần nhau).
- Bản dựng sau khi quay dùng chữ "Đang nhập…" / "Đã nhập" tiếng Việt (trước đây ra tiếng Anh).
- Nghiệm thu S25: `scripts/qa/ux_mark_timing.sh` + `maestro/ux_mark_timing.yaml` PASS (lượt 3). Flutter test 395/395, analyze sạch, Kotlin unit test đạt. Chi tiết: `docs/PLAN_CHE_DO_QUAY.md`.

## [2026-10-31] Build và kiểm thử iOS qua Mac (SSH)
- iOS build được: Simulator Debug và máy thật `--no-codesign` (22 MB). Trên Mac: Flutter test 387/387, analyze sạch. App mở trên iPhone 17 Simulator, không crash.
- BLOCKED: smoke test Maestro (Mac thiếu Java), kiểm trên iPhone thật (chưa có máy và chứng chỉ ký).
- Phát hiện chưa sửa: `Info.plist` trùng 3 khoá quyền; repo chưa ghi phần tích hợp CocoaPods.
- Thêm `scripts/qa/ios_qa.sh` (chạy trên Mac) và `maestro/ios_smoke.yaml`. Báo cáo: `docs/IOS_BUILD_TEST_REPORT.md`.

## [2026-10-31] Lượt QA cuối
- Sửa: bảng công cụ của editor cuộn về đầu khi đổi công cụ hoặc mục chọn (trước đó giữ vị trí cuộn của công cụ trước, che các điều khiển đầu bảng).
- Sửa: `RecorderService` dọn tệp tạm của bản ghi bị giết (`cache/rec`) khi bắt đầu quay.
- Độ bền: giết app trong lúc quay làm mất toàn bộ bản ghi (video chỉ hoàn tất khi Dừng); ghi nhận là giới hạn, chưa sửa (cần đổi cách ghi tệp).
- Kịch bản Maestro: e16, g7, s1_icon_audit, store_vi, store_en, store_video_a/b, e2_overlays, e3_motion, store_pro; flow phụ `panel_find`; flow + script `ux_kill_recording`.
- 18 flow: 14 PASS, 4 FAIL (đã có sửa kịch bản, chưa chạy lại vì S25 mất kết nối). Flutter test 387/387, analyze sạch. Chi tiết: `docs/NGHIEM_THU_2026-10-31.md`, mục "Lượt QA cuối".

## [2026-10-31] Nghiệm thu tồn đọng: app bên thứ ba, 18 flow, phục hồi khi dựng/xuất dài
- Báo cáo đầy đủ (PASS / FAIL / BLOCKED): `docs/NGHIEM_THU_2026-10-31.md`.
- Sửa `Exporter.kt`: bắt đầu xuất thì dọn tệp tạm của lần xuất bị giết (`cache/export`, `export_rev`, `export_pip`).
- Sửa `recorder_controller.dart`: việc dựng bản tự động từ lần bấm được ghi lại trước khi dựng (`draft.pending`) và làm tiếp ở lần mở app sau nếu bị giết giữa chừng (tối đa 2 lần). `SettingsStore` thêm `getString/setString/remove`. Test mới `draft_resume_test` (5).
- Kịch bản Maestro (không đổi kỳ vọng sản phẩm): e2_pick_probe, e2_pip_s25 chọn tệp theo tên; e2_overlays, e8_tools_zoom, store_pro thêm bước vuốt bảng trên S25. Flow mới: `ux_third_party`, `ux_long_export`, `ux_long_kill_a/b`. Script mới: `run_flows18.ps1`, `ux_third_party.ps1`, `ux_long.ps1`, `ux_long_kill.ps1`, `ux_draft_kill.ps1`.
- Flutter test 387/387, analyze sạch.

## [2026-10-31] Trình chỉnh sửa hai chế độ Cơ bản / Nâng cao
- **Cơ bản (mặc định):** 6 tab: Cắt, Dấu, Chữ, Tốc độ, Âm thanh, Xuất (tab Xuất mở hộp xuất, giống nút Xuất ở trên). **Nâng cao** thêm hàng thứ hai: Chuyển cảnh, Hình ảnh, Chèn hình, Che vùng, Phóng to, Dựng tự động. Hai nút chọn chế độ kèm một dòng giải thích ngay dưới các tab; chế độ được nhớ giữa các lần mở (`editor.advanced`).
- **Chuyển chế độ chỉ đổi cái hiện ra**, không đụng dữ liệu bản dựng (dấu, chữ, zoom, tốc độ, vùng che...). Chọn một clip của công cụ nâng cao trên timeline khi đang ở Cơ bản thì tự hiện Nâng cao trong phiên đó (không ghi nhớ). Về Cơ bản từ một công cụ nâng cao thì rơi về Cắt.
- Tên hiển thị rõ hơn (id và mã nhận diện không đổi): Hình → Hình ảnh, Lớp phủ → Chèn hình, Che → Che vùng, Phóng → Phóng to, Tự động → Dựng tự động.
- Các flow Maestro cũ dùng công cụ nâng cao gọi thêm `helpers/editor_advanced.yaml` (tự bật Nâng cao nếu đang bị ẩn; 18 flow, chưa chạy lại từng cái trên máy).
- Nghiệm thu S25 (RUNTIME_VERIFIED, `scripts/qa/ux_modes.ps1` + `maestro/ux_editor_modes.yaml`): mặc định Cơ bản (6 tab, không có Che/Phóng/Chuyển cảnh), thêm chữ ở Cơ bản, sang Nâng cao thấy đủ 12 tab, về Cơ bản chữ/dấu/zoom/tốc độ vẫn còn trên timeline, xuất từ tab Xuất: video có chữ "Văn bản", zoom và 3 dấu vòng ở phím 7, 5, 9; thoát và mở lại app thì chế độ còn nguyên (cả Nâng cao lẫn Cơ bản). Flutter test 382 (mới `editor_modes_test` 4), analyze sạch.
- **Chưa kiểm được:** dấu tự động trên app không phải Samsung. Thử với Chrome không dùng được: Chrome hiện trang chủ cá nhân và lần bấm làm đổi cả trang; script đọc dự án khi bản dựng còn chạy nên kết quả (2 dấu, lệch chỗ) không đáng tin. Đã bỏ flow đó. Cần một app có thay đổi nhỏ tại chỗ bấm (như máy tính) và không chứa dữ liệu cá nhân. Ghi chú thêm: vị trí dấu tìm từ hình nên bấm làm đổi cả màn hình thì vị trí dễ lệch.
- Việc phát hiện khi thử: bản dựng tự động của video dài mất hơn 5 giây; tắt app ngay lúc đó sẽ cắt ngang bản dựng (chưa kiểm xem app có tự dựng lại khi mở lại).

## [2026-10-31] Quyền micro bị từ chối: nghiệm thu và lối thoát "Quay không thu tiếng"
- Nghiệm thu S25 (RUNTIME_VERIFIED, `scripts/qa/ux_mic.ps1` + `maestro/ux_mic_denied.yaml`): thu hồi quyền micro, bấm Quay -> "Sẵn sàng quay chưa?" liệt kê Micro với nút Bật, nút chính xám "Còn thiếu quyền"; bấm Bật rồi "Không cho phép" -> vẫn ở màn đó, chưa quay.
- Thêm nút "Quay không thu tiếng" (`ready_check_screen.dart`, chỉ hiện khi thiếu micro): đặt âm thanh = Không rồi quay tiếp, người từ chối micro không bị kẹt. Test `purpose_test` +1 (Flutter 378).
- Lưu ý khi kiểm thử: Maestro tự cấp mọi quyền khi `launchApp`, nên flow phải khai `permissions: android.permission.RECORD_AUDIO: deny`; hộp "Chia sẻ màn hình" bị bỏ lại từ lần chạy trước làm kết quả sai. Script trả lại quyền và xoá khoá `rec.audio` (về mặc định Micro) sau khi chạy.

## [2026-10-31] Sửa lỗi: chỉnh sửa trong "Sửa thêm" không vào bản "Xuất ngay"
- Lỗi tìm ra khi làm thử như người dùng: quay, bấm Sửa thêm, đổi dấu, quay lại, bấm Xuất ngay thì video xuất vẫn là bản cũ. Nguyên nhân: màn kết quả giữ bộ điều khiển cũ; đóng nó (khi rời màn hoặc xuất) tự lưu bản cũ đè lên bản editor vừa lưu.
- Sửa (`result_screen.dart`): đóng bộ điều khiển TRƯỚC khi mở editor (chưa có thay đổi nào nên lưu vô hại), quay về thì chờ 0,8 giây cho editor ghi xong rồi nạp lại dự án; xem trước và xuất dùng bản mới.
- Nghiệm thu S25 (RUNTIME_VERIFIED): `ux_real.ps1` quay + bấm 7/5/9, "Chọn tất cả" dấu, đổi sang Vòng tròn, quay lại, Xuất ngay. Dự án trong cơ sở dữ liệu: 3 dấu `circle`; video xuất (`ESR_edit_20261031_161052`) có vòng tròn ở phím 7, 5, 9, không còn số. Trước khi sửa cùng quy trình ra 3 dấu số.
- Chọn riêng một dấu trên timeline rồi đổi: dự án chỉ đổi dấu đó (`circle`, `number`, `number`), xác nhận bằng cơ sở dữ liệu.

## [2026-10-31] Làm thử như người dùng thật (quay có bấm, xem kết quả, sửa)
- `maestro/ux_real_user.yaml` + `scripts/qa/ux_real.ps1`: bắt đầu như người mới (file cài đặt được sao lưu vào `test-results/prefs_backup_real.xml`, không trả lại), chọn "Quay hướng dẫn tự động", quay máy tính Samsung và bấm 7/5/9, dừng, xem kết quả, mở editor, mở "Đổi tất cả dấu". Video thử được GIỮ để người dùng tự xem và tự xoá; script không xoá gì.
- Thấy được khi chạy thật (RUNTIME_VERIFIED trên S25 Ultra): màn kết quả phát đúng kèm dấu số 2 và zoom vào phím; editor mở ra có 4 clip, 3 dấu, 3 đoạn tăng tốc.
- Sửa sau khi xem như người dùng: vùng xem trước ở màn kết quả thiếu mã nhận diện (`result_preview`); editor mở ra phóng timeline quá gần nên không thấy dấu và clip, nay tự thu vừa cả video khi đã có dấu/chữ/zoom/nhiều đoạn (`zoomToFit(share: 0.46)`), giới hạn thu nhỏ timeline hạ từ 0,01 xuống 0,003 px/ms để video 30 giây vừa màn hình.

## [2026-10-31] Chọn nhanh bằng ô tick, xem trước có dấu, đổi dấu hàng loạt, chọn nhiều trên timeline
- **Chọn nhanh** (`features/purpose/quick_options.dart`, dưới nút Quay to): ô tick Micro / Âm thanh máy, chọn Độ nét; Hướng dẫn thêm: Ghi mọi lần bấm, Đánh số bước, Phóng to vào chỗ bấm và chọn dấu tự động; Game: chọn dấu khi chạm. Mỗi lần tick lưu ngay qua `recSettingsProvider` / `markerSettingsProvider` (test `purpose_test` kiểm khoá `rec.audio` đã ghi). Nút Quay lên trước phần này để luôn thấy không cần cuộn; khi đã chọn mục đích chỉ hiện 1 video gần đây.
- **Màn kết quả** (`result_screen.dart`): xem trước dùng chính `EditorStage` + `PlaybackDriver` của editor nên thấy dấu, zoom, số bước của bản dựng tự động; chạm để phát/tạm dừng, có thanh tua. Xem trước lỗi vẫn xuất được.
- **Đổi dấu hàng loạt** (`AutoDirector.restyleMarkers`, `EditorController.restyleMarkers`, mục gập "Đổi tất cả dấu" đầu bảng Dấu): đổi loại (mũi tên → chạm, số...), màu, độ dày. Áp cho các dấu đã chọn, không chọn gì thì áp cho tất cả; một lần hoàn tác. Dấu đổi loại được vẽ lại đúng chỗ nó chỉ vào; đổi sang Số bước thì đánh số lại.
- **Chọn nhiều trên timeline**: hàng nút trên timeline: Chọn nhiều, Chọn tất cả, Từ đây đến hết, Bỏ chọn; chạm dấu để chọn thêm khi đang bật.
- Test: Flutter 377/377 (mới `batch_markers_test` 8, `purpose_test` +1), analyze sạch. Maestro `ux_simple_flow` (chọn nhanh, mở xem trước, đổi dấu hàng loạt, Chọn nhiều/Chọn tất cả, xuất 720p) đạt trên S25 Ultra.
- Chưa nghiệm thu trên máy: bản quay thử không có lần bấm nên chưa xem được dấu tự động trong xem trước; dấu đổi loại mới xác nhận bằng unit test và ảnh editor, chưa so sánh từng điểm ảnh. Đổi dấu theo nhóm đã chọn (chạm từng dấu) mới có unit test.
- Lỗi đã sửa dọc đường: khung chọn nhanh dùng `Container` có màu bọc ô tick làm mất hiệu ứng chạm (đổi sang `Material`); hàng nút chọn nhiều không vẽ lại khi bật (thiếu `ListenableBuilder`).

## [2026-10-31] Màn kết quả: chọn chất lượng xuất
- `result_screen.dart`: thêm hàng chọn chất lượng (Gốc / 1080p / 720p / 480p) trên nút "Xuất ngay"; mặc định Gốc, dùng lại nhãn đã có. Chọn xong "Xuất ngay" xuất đúng mức đó.
- `maestro/ux_simple_flow.yaml`: chọn 720p trước khi xuất. `scripts/qa/ux_flow.ps1`: chữ nút "hướng dẫn" đổi sang regex ASCII (dòng lệnh Windows làm hỏng chữ có dấu) và thêm BOM cho file.
- Nghiệm thu S25 (RUNTIME_VERIFIED): `ux_flow.ps1 -Purpose tutorial` đạt; file xuất rộng 720 px (720x1560). Flutter 368/368, analyze sạch. Video thử đã dọn bằng `qa_data.ps1`; hai video thật 093649 và 094748 còn nguyên.
- Sự cố khi nghiệm thu: `flutter install` đã gỡ bản app cũ trên S25 (mất cài đặt và dự án sửa dở; video không mất). Cài đặt khôi phục từ bản sao lưu cũ. Lần sau dùng `adb install -r`, không dùng `flutter install`.
- Chưa làm: dựng sẵn xem trước theo mẫu; trình chỉnh sửa Cơ bản / Nâng cao; quyền micro bị từ chối trên máy thật; dấu tự động trên app khác.

## [2026-10-31] UX đơn giản: chọn mục đích, một nút Quay, kiểm quyền, màn kết quả
- **Bước 1** `features/purpose/purpose.dart`, `purpose_screen.dart`: lần đầu mở app (sau phần giới thiệu) hỏi "Bạn muốn làm gì?": Làm video hướng dẫn / Quay game / Quay thường (có "Bỏ qua, quay thường"). Lưu khoá `purpose` (0/1/2, không có = chưa chọn) trong SharedPreferences hiện có, và áp bộ cài đặt sẵn qua `applyPurposeToMarkers`: hướng dẫn = quay sạch + nghe lần bấm + dấu số + phóng to; game = chấm tay, không phóng to; thường = tắt hết. Màu, kiểu, độ dày dấu của người dùng giữ nguyên.
- **Bước 2** `record_screen.dart`: một nút lớn, chữ theo mục đích ("Quay hướng dẫn tự động" / "Quay game" / "Quay video"). Thẻ cấu hình quay và "Đổi mục đích" nằm trong mục gập "Nâng cao". Người đã dùng app từ trước (chưa chọn mục đích) vẫn thấy màn cũ y nguyên, kèm một thẻ mời chọn mục đích.
- **Bước 3** `ready_check_screen.dart`: chỉ khi đã chọn mục đích; bấm Quay mà thiếu micro / hiển thị trên ứng dụng khác thì hiện "Sẵn sàng quay chưa?" liệt kê quyền, mỗi dòng nút Bật (micro hỏi lần đầu, sau đó mở cài đặt app; quyền hiển thị mở trang hệ thống; tự kiểm lại khi quay về app). Nút "Sẵn sàng quay" chỉ mở khi đủ. Thông báo chỉ là gợi ý.
- **Bước 4** `result_screen.dart`: khi đã chọn mục đích, quay xong hiện "Quay xong rồi" (video xem trước + Xuất ngay / Sửa thêm / Quay lại) thay cho thanh báo. "Xuất ngay" đợi bản dựng tự động của lần quay (`RecorderController.draftReady`) rồi xuất chất lượng gốc. "Sửa thêm" mở trình chỉnh sửa đầy đủ như cũ. Màn mở lại danh sách video vài lần nếu file mới chưa có trong danh sách (trước đó nút Xem cũng có thể im lặng).
- Sửa kèm: hai nút Tạm dừng / Dừng ở màn đang quay co lại được trên máy hẹp (trước đó tràn 8 px ở 360 dp).
- Đường cũ không đổi: chưa chọn mục đích thì màn Quay, thanh báo "Đã lưu ... Xem", báo thiếu quyền đều như trước. 6 hiệu ứng chữ và phụ đề tự động không bị đụng.
- Test: Flutter 368; Maestro `ux_simple_flow` (qua `scripts/qa/ux_flow.ps1`), `clean_auto_touches`, `settings_layout` đạt trên S25 Ultra.

## [2026-10-31] Bỏ lần bấm "Dừng quay" khỏi các bước tự dựng
- `RecorderController.stopTapWindowMs = 1200`: các lần bấm trong 1,2 giây cuối video là bấm nút dừng nên không đưa vào dựng tự động. Test: Flutter 349. S25 Ultra: quay sạch bấm 7/5/9 rồi Dừng cho đúng 3 dấu (trước đó 4).

## [2026-10-31] Dựng tự động dùng đúng dấu người dùng chọn
- Trước đây dựng tự động chỉ gắn dấu số (hoặc gợn sóng) và bỏ qua dấu, màu, độ dày, thời gian hiện đã chọn. Nay: Cài đặt → Dấu → nhóm 4 có hàng chọn "Dấu tự động gắn vào mỗi lần bấm" (ngón tay, gợn sóng, mũi tên, vòng tròn, khung, nét vẽ, số; mặc định số, khoá mới `marker.autoType`). Màu, độ dày, thời gian hiện lấy từ nhóm 1 và 2.
- `AutoDirector.tapSpec` dựng hình quanh chỗ bấm: vòng tròn tròn thật trên màn hình, khung chữ nhật, mũi tên chỉ từ góc dưới phải, nét gạch chân. `DirectorOptions` thêm `markerType/markerColor/markerThickness/markerHoldMs`; không đặt thì giữ luật cũ.
- Test: Flutter 347, Maestro `clean_auto_touches` (chọn vòng tròn) PASS trên S25: 4 vòng tròn quanh phím 7/5/9, 4 lần phóng to.

## [2026-10-31] Quay sạch tự nhận lần bấm (không lắc, không vùng ẩn) + Cài đặt chia nhóm rõ
- **Nghe mọi lần bấm khi quay sạch** (`overlay/TouchWatcher.kt`): cửa sổ ẩn 1x1 px dùng `FLAG_WATCH_OUTSIDE_TOUCH`, Android báo `ACTION_OUTSIDE` cho mỗi lần chạm ở bất kỳ đâu. Không vẽ gì (video vẫn sạch), không cần lắc máy, không cần chạm vùng ẩn, không quyền mới. Chỉ ghi THỜI ĐIỂM (Android giấu vị trí chạm của app khác); không ghi nội dung màn hình hay phím gõ.
- **Tìm chỗ bấm từ hình ảnh** (`TouchScan.locate` + `reaction`): so khung ngay trước lần chạm với các khung sau (mỗi 40 ms, tới 680 ms), ngưỡng thấp (vệt sáng của phím vừa bấm rất mờ), vùng thay đổi liên thông lớn nhất, khung phản ứng đầu tiên quyết định; thay đổi gần cả màn hình (đổi trang) thì không có vị trí. Đo trên S25 Ultra bằng máy tính Samsung: phím 7 / 5 / 9 cho (0,17-0,18 ; 0,55-0,58) / (0,40 ; 0,68) / (0,62-0,66 ; 0,58).
- **Tự dựng ngay khi quay xong** (`recorder_controller._saveDraft`): dấu số tại chỗ bấm, phóng to, dừng hình, chú thích "Bước N" cho lần bấm không biết chỗ. Nguồn phát hiện mới `TouchSource.auto` (mặc định; lưu khoá mới `marker.touchSourceV2`, lựa chọn "Thủ công" cũ không còn che mất nó). Các nguồn cũ (chấm trắng, thủ công, tắt) giữ nguyên.
- Hạn chế đã biết: màn hình hệ thống chặn cửa sổ phủ (Cài đặt, hộp xin quyền) nên không nghe được ở đó (quy tắc Android); lần bấm vào nút "Dừng quay" của chính app cũng được tính thành một bước cuối.
- **Cài đặt chia nhóm** (`settings/section_header.dart`): "Ứng dụng / Quay màn hình / Trợ giúp và thông tin", mỗi nhóm có một dòng mục đích và biểu tượng. Màn "Dấu đánh dấu" thành 4 nhóm đánh số: 1 Kiểu dấu, 2 Dấu hiện bao lâu, 3 Cách đánh dấu khi quay, 4 Tự động dựng sau khi quay (tách khỏi phần cách đánh dấu; khi đang ở chế độ chấm nhỏ thì nói rõ vì sao chưa dùng được và có nút bật Quay sạch). Mô tả các mục viết lại cho người mới. Có ghi chú: vài màn hình hệ thống chặn vùng ẩn.
- Test: Flutter 345, Android 92, Maestro `clean_auto_touches`, `settings_layout` PASS trên S25 Ultra.

## [2026-10-29] Dựng từ lần chạm: phân loại chạm/bàn phím, dừng hình tại chỗ chạm, chấm trắng "Hiển thị lần chạm"
- **Quyết định về Trợ năng: vẫn KHÔNG dùng** (Google Play chỉ chấp nhận cho app hỗ trợ người khuyết tật, và dịch vụ này đọc được cả ô mật khẩu). Vì vậy mục "Cơ bản" bị bỏ; còn **Tắt / Chấm trắng / Thủ công** (Cài đặt → Dấu → chế độ sạch → "Phát hiện lần chạm"). Hệ quả: app **không đọc nội dung gõ** và không có công tắc "đọc nội dung ô nhập" (không có nguồn dữ liệu để đọc); video chỉ hiện "Đang nhập…" / "Đã nhập".
- **Dữ liệu mỗi lần chạm** (`RecMark`): thêm `kind` (tap/input/swipe/noise), `group`, `app`, `sensitive`, `pauseMs`, `zoom`, tùy chọn; dữ liệu cũ đọc thành `tap`. Dấu đặt tay ghi `kind=tap`.
- **Phân loại** (`touch_log.dart`, thuần Dart, có test): vuốt (đi xa ≥ 5% bề rộng) → `swipe`; chạm lặp < 250 ms cùng chỗ → `noise`; từ 3 chạm liền nhau (cách nhau ≤ 2 s) ở 45% dưới màn hình → một cụm `input` (bàn phím). Chạm không biết vị trí thì không bao giờ là bàn phím. Hạn chế: "bàn phím" nhận theo vùng màn hình, chưa nhận theo tên app bàn phím (cần Trợ năng).
- **Quét lần chạm** (`TouchScan.kt`): "chấm trắng" so các khung cạnh nhau (8 khung/giây, ảnh 108×240) để tìm một đốm tròn nhỏ xuất hiện/di chuyển rồi nối thành lần chạm (có x, y, thời gian, quãng đi); "đổi khung" chỉ tìm lúc màn hình đang yên bỗng đổi nhiều (không có vị trí). Nếu chấm trắng không tìm thấy gì thì tự dùng đổi khung. **Chưa chỉnh thông số trên máy thật** (không có điện thoại kết nối lúc làm); JUnit chỉ kiểm logic trên ảnh tổng hợp.
- **Hướng dẫn bật Hiển thị lần chạm**: hộp thoại 3 bước, nút mở thẳng "Thông tin điện thoại" / "Tùy chọn nhà phát triển", tự kiểm đã bật chưa (`touchSetup`).
- **Editor → Tự động → "Dựng từ lần chạm"**: một bước hoàn tác gồm dấu số/ripple tại mỗi lần chạm, **một bước "Nhập liệu"** thay cho từng phím ("Đang nhập…" trước và trong lúc gõ, "Đã nhập" sau đó, dừng 0,5 s trước/sau, phóng nhẹ vào ô nhập nếu biết vị trí), và **dừng hình** tại chỗ chạm (0–1,5 s, mặc định 0,8 s; chạm cách nhau < 1,5 s dùng chung một lần dừng; đoạn dừng không bị tua nhanh). Không biết vị trí → chỉ chú thích "Bước N" + dừng hình, không phóng to. Nút "Xem thử chỗ dừng đầu tiên"; cài đặt xử lý nhập liệu: gộp (mặc định) / từng phím (≤ 4 phím) / bỏ qua.
- Chưa làm: che chấm trắng bằng dấu đẹp, kéo khung vùng bỏ qua, thời gian dừng riêng từng lần trên giao diện (dữ liệu đã có `pauseMs`).

## [2026-10-29] Chọn video từ máy, khung chỉnh overlay, xoay tự do, timeline và nút phát ổn định hơn
- **Chọn video từ máy** (Thư viện → "Chọn video từ máy"): bộ chọn của hệ thống (`ACTION_OPEN_DOCUMENT`), mở thẳng editor; **không sao chép** vào thư viện app, **không quét** cả thư viện ảnh. Giữ quyền đọc lâu dài của tệp đã chọn; kích thước lấy theo chiều hiển thị (có tính cờ xoay 90/270 của video quay dọc).
- **Kích thước xem trước**: bảng công cụ thấp hơn (1/5 màn hình, cuộn được) và đệm gọn → khung xem trước lớn hơn rõ rệt. Zoom/pan hai ngón, nút "n,n×" và chạm đúp để về vừa khung vẫn như đợt trước (chỉ để xem, không xung đột với kéo/chọn lớp).
- **PiP**: kích thước video PiP luôn là kích thước **đang hiển thị** (kể cả khi có cờ xoay). Trước đây bộ xuất dùng kích thước thô của khung (ngang) cho video dọc nên xuất hiện viền đen quanh video; nay bản sao trung gian dùng đúng kích thước đã hiển thị (cả với dự án cũ). Chiều rộng PiP = `widthFrac` × bề rộng khung hình ra ở cả xem trước lẫn xuất.
- **Khung chỉnh overlay**: chọn marker/chữ/ảnh/hình/PiP/vùng che có khung với **tay nắm** ở bốn góc (đổi cỡ; vùng che và hình tròn/chữ nhật kéo từng góc) và **núm xoay** phía trên (chữ, ảnh, hình, marker; bắt vào 0/45/90…); **vạch hút** giữa/mép khung khi kéo. Tay nắm giữ cỡ cố định khi zoom xem trước; khung nhỏ chừa phần thân để kéo. Một bước hoàn tác cho mỗi lần kéo.
- **Xoay tự do** (Hình ảnh → "Xoay tự do", −45°…45°, cộng với nút xoay 90°): tự phóng đủ để **không có góc trống** (hệ số `cos θ + k·sin θ`, cùng công thức ở Dart và Kotlin). Xuất dùng `ScaleAndRotateTransformation`.
- **Timeline**: vùng nắm cắt rộng hơn (24 dp, tay nắm 8×26), giữ chạm kéo clip có **vạch chèn** to hơn kèm chấm hai đầu, **tự cuộn** khi kéo sát mép, rung nhẹ mỗi lần đổi vị trí chèn; thứ tự tính theo điểm giữa nên không cần chính xác.
- **Nút phát**: phát/tạm dừng chạy tuần tự (trước đây hai lần bấm sát nhau có thể để player chạy dưới màn hình "tạm dừng"), có vòng xoay khi đang xử lý, lỗi từ player không còn làm nút kẹt ở trạng thái "đang phát". Test: bấm 10 lần liên tiếp.

## [2026-10-28] Zoom hai ngón, hiệu ứng giọng + giảm ồn, phụ đề tự động, giao diện gọn hơn
- **Zoom khung xem trước** (chỉ để xem, không đổi dự án, ảnh lưu khung hình hay video xuất): chụm hai ngón/kéo khi **không chọn lớp** → zoom 1×–5× quanh điểm chạm; **đang chọn lớp** → chụm vẫn đổi cỡ/xoay lớp như cũ. Chạm/kéo/đặt lớp đúng vị trí khi đang zoom (quy đổi qua `ViewZoom`); nhãn "n,n×" hoặc chạm đúp để về vừa khung; màn hình toàn màn hình giữ zoom riêng. Test: 10 widget test + `integration_test/editor_zoom_test.dart` trên Oppo CPH2203 (3,0× → kéo → 5,0× → đặt lại → chạm đúp → toàn màn hình), bắt được một lỗi thật (cây widget đổi khi nhãn hiện làm đứt cử chỉ đang chụm).
- **Hiệu ứng giọng + giảm ồn** cho giọng lồng tiếng (không đụng nhạc nền): trầm, cao, sóc chuột (đổi cao độ Sonic), robot, echo, vang; giảm ồn Tắt/Nhẹ/Mạnh (trừ phổ nhiễu từ các khung yên nhất, làm mượt), giới hạn đỉnh để không méo/clip. Xử lý **một lần** ra file m4a, xem trước và xuất cùng dùng file đó (`AudioTrack.playPath`); bản gốc giữ nguyên, "Gốc + Tắt" khôi phục, mỗi thay đổi một bước hoàn tác. Đo trên Oppo CPH2203: cao độ 440 Hz × 0,78/1,25/1,6 → 342/550/704 Hz; tiếng ồn ở quãng nghỉ giảm 6,3 dB (nhẹ) / 11,9 dB (mạnh), giọng đổi ≤ 0,5 dB; đỉnh ≤ −0,5 dBFS; qua giao diện editor + xuất: giọng 1000 Hz ra 780 Hz. JUnit `DspTest` (10), Dart `voice_fx_test` (9).
- **Phụ đề tự động** (Chữ → "Tạo phụ đề tự động"): dùng bộ nhận dạng giọng nói **có sẵn của Android, chỉ chạy trên máy** (API 33+) — không thêm thư viện, không mô hình đóng kèm, không quyền INTERNET, APK không phình. Tách âm thanh, cắt theo khoảng lặng (`Chunker`), nhận dạng từng cụm, xếp chữ ≤2 dòng × 32 ký tự (cụm dài tách theo độ dài), không chồng nhau; một bước hoàn tác; làm lại thay các phụ đề tự động trước đó, giữ phụ đề tay/SRT. Việt/Anh; gói ngôn ngữ chưa có do **Android** tải (nút "Tải gói ngôn ngữ"). Trên máy này bộ nhận dạng trả chữ qua kết quả từng phần khi nạp tệp: dùng kết quả từng phần mới nhất. Đã kiểm với lời nói tiếng Việt thật (giọng đọc của máy → video): đúng cả 3 câu, đúng thời điểm, hoàn tác/làm lại, xuất có phụ đề. Tiếng Anh: hệ thống chưa tải xong gói trong 4 phút nên chưa kiểm. PRIVACY + trang web cập nhật. JUnit `ChunkerTest` (6), Dart `auto_captions_test` (9).
- **Giao diện gọn**: biểu tượng 22 dp (trước 24), nút ≥ 44 dp (trước 48 và 40 ở thanh phát), thanh dưới 64 dp, tab công cụ editor 44 dp với viên 40×24, khay dấu đệm 6 dp, đồng hồ thanh phát co lại thay vì tràn. Ảnh trước/sau: `docs/qa/icons_before_after.png`; kiểm tràn bằng `integration_test/ui_audit_test.dart` (bắt được biểu tượng đen và tràn 18 px trong lúc làm).
- APK release 60,78 MB (+0,65 MB), quyền không đổi (không INTERNET).

## [2026-10-28] Cài đặt dấu: xem thử dính đầu trang, thời gian hiệu ứng 0,5–10 s; đợt 3 trình dựng (một phần)
- **Cài đặt → Dấu đánh dấu**: khung "Xem thử" nhỏ gọn hơn (≈250 dp thay vì tới 380) và **dính ở đầu trang**: cuộn xuống chỉnh thì thu thành dải ≈108 dp quanh dấu, cuộn lên trở lại như cũ; nút đổi sáng/tối luôn ở góc khung (và vẫn có nút "Nền sáng/Nền tối" ở đầu trang). Khung được dựng một lần ở kích thước cố định, chỉ cửa sổ nhìn thay đổi nên không giật.
- **Thời gian hiệu ứng dấu** là thanh trượt **0,5–10 s** (bước 0,5 s, hiện số giây, mốc "Ngắn · 0,5 s"/"Dài · 10 s"), lưu lại (`marker.hold`, giá trị cũ ngoài dải được kéo về dải). Tính **từ lúc nhả tay đặt xong** (trước đây tính từ lúc thoát chế độ đánh dấu nên dấu có thể dính vô hạn khi tắt "tự thoát"); hết giờ thì mờ dần rồi biến mất, kể cả khi vẫn ở chế độ đánh dấu hay đã chuyển trang/app; có lần vẽ lại cuối để lớp phủ không giữ khung cũ. Xem thử, quay trực tiếp, chỉnh sửa và xuất dùng chung `markerHoldMs` (kẹp 0,5–10 s ở cả Dart và Kotlin).
- Đo trên Oppo CPH2203 từ video quay (`scripts/qa/marker_lifetime.py`): hold 0,5 s → ngón tay ≈0,8 s, mũi tên ≈1,0 s; hold 10 s → dấu ngón tay ≈10,5 s, đi theo sang màn hình chính rồi tự hết; tắt "tự thoát" (vẫn ở chế độ đánh dấu) hold 0,5 s → ≈1,0 s.
- Maestro mới: `g2d_marker_preview_sticky`, `g2e_hold_short`, `g2e_hold_long`, `g2e_hold_stay`; helper `set_marker_hold_min/max`. Test Dart 199.
- **Đợt 3 (một phần)**: vùng che **di chuyển** (điểm đầu/điểm cuối, trượt mượt trong suốt clip, mọi kiểu vùng; khối đặc nay cũng đi qua shader GL) — `e11_region_motion` PASS, khối đo được trượt từ 45 % xuống 70 % chiều cao trong 3 s. **Sóng âm trên timeline** (`EditorMedia.waveform`, thanh đối xứng mờ trong thanh đoạn video, theo âm lượng và đảo chiều khi chạy ngược) — `e12_waveform` PASS, đã xem ảnh timeline trên Oppo CPH2203. Chưa làm: hiệu ứng giọng, giảm ồn, phụ đề tự động từ giọng nói.

## [2026-10-28] Đợt 2 trình dựng kiểu CapCut: làm mờ, mosaic, tiêu điểm
- Tab **Che** nay có 4 kiểu vùng: **khối đặc**, **làm mờ**, **mosaic**, **tiêu điểm** (làm tối phần còn lại để nhấn mạnh một vùng) + thanh cường độ. Đổi kiểu của vùng đã đặt được, một bước hoàn tác. Dự án cũ mở như khối đặc.
- Bản xuất: một lượt GL riêng (`RegionFx.kt`, `RegionEffect`) chạy trên chính video, đặt TRƯỚC mọi lớp phủ nên dấu chỉ điểm vẫn đọc được; góc bo, mép mềm 1 px, mờ vào/ra 120 ms. Mosaic ô 2–8% bề rộng khung, làm mờ bán kính 1,5–4,5%, tiêu điểm tối 35–85%.
- Xem trước: làm mờ bằng BackdropFilter, mosaic bằng shader thật (`shaders/mosaic.frag`, cần Impeller; nơi không hỗ trợ thì làm mờ mạnh + lưới mờ để vẫn che được), tiêu điểm vẽ lớp tối có lỗ. Công thức tham số dùng chung Dart/Kotlin (`RegionMath`, cùng vector test). Khác biệt biết trước: xem trước không làm mờ dần vào/ra cho làm mờ/mosaic.
- Test: Dart 194, JUnit `RegionMathTest`; Maestro `e10_regions` PASS trên Oppo CPH2203. Đã xem khung hình video xuất: chữ bị làm mờ / chia ô / vùng tiêu điểm sáng giữa nền tối đúng vị trí; xem trước trên máy khớp.
- QA: trạng thái "ẩn công cụ" được nhớ nên flow mới dùng `helpers/ensure_tools_open`.

## [2026-10-28] Đợt 1 trình dựng kiểu CapCut: phụ đề SRT và kiểu chữ dựng sẵn
- **Nhập phụ đề .srt** (tab Chữ): mỗi dòng thành một chữ có hộp nền ở đáy khung, một bước hoàn tác. `lib/features/editor/srt.dart` đọc được BOM, CRLF, dấu chấm thay dấu phẩy, thiếu số thứ tự, thẻ `<i>` và `{n8}`; dòng ngoài độ dài video bị cắt/bỏ. Giờ phụ đề tính theo thời gian video gốc.
- **6 kiểu chữ dựng sẵn** (Cổ điển, Phụ đề, Vàng, Neon, Gọn, Nhãn) ngay dưới ô nhập chữ, một hàng cuộn ngang; chỉ đổi giao diện.
- Test: Dart 186 (`subtitles_test`), Maestro `e9_subtitles` PASS trên Oppo CPH2203 (Android 13): nhập SRT qua bộ chọn hệ thống, áp kiểu, xuất 480p; khung hình xuất có phụ đề "Xin chao" đúng vị trí.
- Ghi chú QA: `scripts/qa/push_test_media.ps1` đẩy thêm `esr_subs.srt`; bộ chọn Oppo không liệt kê file này ở "Gần đây" nên flow mở thư mục "Tải xuống"; `reset_rec_settings` cuộn tới nút "Đóng" trên màn hình ngắn; trên Oppo chạy flow không dùng `-Cold`.

## [2026-10-28] Chỉnh phóng to, chờ sau khi đánh dấu, ẩn công cụ, xem toàn màn hình
- **Chờ sau khi đánh dấu**: trước đây cố định 900 ms rồi mới bấm được. Nay có thanh trượt 0–3 s trong Cài đặt dấu (`marker.exitDelay`, mặc định 0,9 s; chỉ hiện khi bật "Tự thoát chế độ chỉ điểm"). Đi qua `RecConfig.markerExitDelayMs` tới `MarkerLayer`.
- **Phóng to**: mỗi clip phóng có thêm tốc độ phóng vào / thu lại (`ZoomItem.inMs/outMs`, 0–2 s, dự án cũ dùng 350 ms). Phóng tự động có mức phóng (1,2–4×), tốc độ và thời gian giữ thêm sau khi dấu mờ; chỉnh được ở bảng "Tự động" và trong Cài đặt dấu (chế độ sạch). Công thức Dart và Kotlin (`ZoomMath`) khớp nhau, có test.
- **Ẩn thanh công cụ** trong trình sửa (nhớ lựa chọn) và **xem toàn màn hình** có xoay ngang, chụm để phóng, thanh tua. Nút "Tự động chạy" đưa lên đầu bảng vì trên màn hình cao nó bị che.
- Test: Dart 180, JUnit `ZoomMathTest` thêm ramp; Maestro mới `e8_tools_zoom`, `g2c_exit_delay`. S25 Ultra: `e8_tools_zoom`, `g2c_exit_delay`, `g7_auto_direct`, `g3_editor`, `e1_edit_core`, `g5_dot_mode` PASS.
- Chưa kiểm tay: cảm giác thực tế của thời gian chờ ngắn (0–0,3 s) khi quay thật, và chụm phóng trong chế độ toàn màn hình (Maestro không giả lập đa chạm).

## [2026-10-27] E1–E7 — Trình dựng video chuyên nghiệp
- **E1** dòng thời gian: chọn nhiều, tách/xoá/nhân đôi, kéo đổi thứ tự, nam châm, đóng băng khung, đoạn trống. **E2** tốc độ hằng/ramp 24 bậc/chạy ngược (≤30 s)/tắt tiếng >2×. **E3** chuyển cảnh (mờ đen/trắng, trượt 4 hướng, phóng). **E4** âm lượng + fade từng đoạn, nhạc từ file, thu giọng, hạ nhạc khi có giọng, chuẩn hoá âm lượng. **E5** xoay/cắt/tỉ lệ/màu. **E6** ảnh, hình vẽ, chữ nâng cao, chuyển động vào/ra, hình-trong-hình. **E7** mẫu xuất, ước lượng dung lượng, GIF, lưu khung hình, xuất nền (ExportService foreground + thông báo + Huỷ), mẫu dự án.
- Xem trước và xuất dùng cùng công thức (golden test Dart↔Kotlin). Dự án JSON v2, tương thích dự án cũ. Quyền mới: FOREGROUND_SERVICE_DATA_SYNC, FOREGROUND_SERVICE_MEDIA_PROCESSING (không INTERNET).
- Chi tiết: `docs/EDITOR_PRO_PLAN.md` (mục 6–7), `docs/EDITOR_PRO_HANDOVER.md`. Flow máy thật: `e1_edit_core`, `e2_overlays`, `e2b_crop_rotate`, `e2_pick_probe`, `e3_motion`, `e4_audio`, `e7_background`.

## [2026-10-27] G7 — Thương hiệu, màn khởi động, trang web, bộ hồ sơ cửa hàng
- **Icon mới** (`lib/theme/brand_mark.dart`, một nguồn cho mọi thứ): giọt "ghi hình" đỏ bóng loáng giữa 3 vòng sóng ánh cầu vồng (cyan/vàng/san hô/tím) trên nền nước sâu; adaptive + monochrome (themed icon) + legacy; `store/icon_512.png`, `store/ios_icon_1024.png`.
- **Màn khởi động**: native theo sáng/tối (`splash_bg`, Android 12+ dùng icon launcher, <12 dùng `splash_logo`) nối liền với intro Flutter (`features/splash/splash_overlay.dart`): cùng huy hiệu cùng vị trí, sóng lan ra, tên + câu giới thiệu hiện dần, tan vào app (1,5 s, chạm để bỏ qua, giảm chuyển động thì tĩnh). Chỉ một lần mỗi lần mở lạnh.
- **Trang web** `site/` (vi + en, không gọi tài nguyên ngoài, sáng/tối): trang chủ, **Chính sách quyền riêng tư**, **Bảo mật**, **Hỗ trợ**. Nội dung dựa trên kiểm quyền thật của bản release (không có INTERNET). `scripts/store/build_site.ps1` điền email/tên từ `store/store_config.json` (từ chối build khi chưa có email); đăng bằng GitHub Pages (`.github/workflows/pages.yml`) hoặc Firebase Hosting (`firebase.json`).
- **Bộ hồ sơ cửa hàng**: `store/store_config.json`, `store/play/answers.json` (Data safety, xếp hạng nội dung, đối tượng, khai báo FGS mediaProjection/microphone, SYSTEM_ALERT_WINDOW, ghi chú cho người duyệt), `fastlane/` (văn bản vi/en, `Fastfile` validate/listing/internal/closed/production), ảnh chụp có khung + feature graphic (`tool/make_store_assets_test.dart`, `scripts/store/make_store_assets.ps1`), video giới thiệu + video chứng minh quyền (`scripts/store/make_videos.ps1`), `scripts/store/check_assets.ps1`.
- **`docs/store/AGENT_PLAYBOOK.md`**: hướng dẫn từng bước cho AI Agent đăng Google Play (điều kiện, ràng buộc an toàn, từng mục Play Console và giá trị, bản phát hành, cảnh báo thường gặp); `APPSTORE_STATUS.md` (chưa có iOS, kế hoạch, tài sản đã sẵn).
- Test: Dart 87 (thêm `splash_test`), Maestro `store_vi`, `store_video_a/b` (chụp/quay tài sản).

## [2026-10-26] G6b — Dấu hiệu ứng nước (gradient + chuyển động)
- Mọi dấu hết màu đơn: `marker/Water.kt` sinh gradient từ màu người dùng chọn (sáng → thân → tối, lệch sắc như ánh sáng qua nước: đỏ → đỏ thẫm, xanh lá → lục lam, xanh lơ → lam…; đen → xanh biển sâu, trắng → xanh nông), bóng loáng và điểm sáng.
- Chuyển động theo vòng 1,4 s (`phaseMs`, hàm thuần của thời gian nên quay trực tiếp, xem trước và xuất video giống nhau): **Chạm** = giọt nước (vũng mềm, 3 vòng sóng lan, giọt bóng ở giữa); **Ngón tay** = vũng + sóng dưới đầu ngón, tay gradient bóng; **Số bước** = bong bóng bóng loáng, thở nhẹ, sóng toả; **Mũi tên** = dải sáng chảy dọc thân, gật nhẹ về phía đích; **Khung/Vòng tròn** = nền nước nhạt trôi, viền có ánh sáng xoay; **Bút** = mực có dải sáng chảy. Vòng báo trước vàng là gradient quay.
- Trình chỉnh sửa/xem thử: native vẽ sẵn 14 pha (`renderMarker(phaseMs)`), `MarkerSprite` đổi pha mỗi 100 ms không nháy; xuất video vẽ liên tục ~30 khung/s. Tôn trọng "giảm chuyển động" (pha 0). 
- Màn Dấu đánh dấu: xem thử + công cụ ở trên, "Cách đánh dấu khi quay" ngay dưới.
- Test: `marker_timing_test` (pha vòng nước); Maestro `g2_marker_gallery`, `g7_auto_direct` + ảnh chụp xem thử các pha.

## [2026-10-26] G6 — Hai cách đánh dấu khi quay (chấm nhỏ · quay sạch dựng sau)
Lý do: khay chọn dấu hiện trong video mỗi lần đánh dấu nên video xuất rất xấu. Cài đặt → Dấu đánh dấu → **Cách đánh dấu khi quay**.
- **Chấm nhỏ ở góc** (mặc định; `overlay/MarkDot.kt`): chọn dấu/màu/độ dày TRƯỚC khi quay; khi quay chỉ còn một chấm 34 dp ở góc (4 góc, kéo được). Bấm chấm → chạm chỗ sắp bấm → dấu báo trước → bấm thật. Nhấn giữ chấm mở thanh điều khiển; nút "Chọn dấu" mở khay và **tự tạm dừng quay** khi khay mở, đóng khay thì tiếp tục — khay không bao giờ lọt vào video. Chạm thân thanh để đóng.
- **Quay sạch, dựng sau** (`HotCorner.kt`, `MarkerLayer(drawLive=false)`): không vẽ gì lên màn hình. Chạm vùng ẩn 56 dp ở góc (hoặc lắc máy hai lần, hoặc nút "Đánh dấu" trong thông báo) → máy rung → chạm chỗ sắp bấm (cú chạm bị nuốt) → bấm thật. Dịch vụ ghi `{tMs, holdMs, spec}` và gửi kèm sự kiện "đã lưu"; Flutter dựng sẵn dự án chỉnh sửa (`AutoDirector.draft`) với các dấu đúng thời điểm, có báo trước 0,5 s.
- **Dựng tự động** (`editor/auto_director.dart`, thuần Dart, có test): phóng to mượt vào từng dấu (gộp dấu gần nhau, không chồng), đánh số lại bước theo thời gian, tua nhanh 4× đoạn màn hình đứng yên (`IdleAnalyzer.kt`: so khung hình khoá ~1 khung/giây bằng luma; không tua phần có dấu/chữ). Tự áp phóng to + đánh số sau khi quay sạch (tắt được); tab **Tự động** trong editor chạy cả ba, hoàn tác một lần.
- Native: `RecConfig.markMode/markCorner/armShake`, quyền `VIBRATE`, `ShakeDetector`, `Haptics`; chuỗi vi/en.
- Test: Dart 82 (thêm `auto_director_test`, `clean_mode_test`), JUnit `IdleAnalyzerTest`; Maestro mới `g5_dot_mode`, `g6_clean_mode`, `g7_auto_direct`; `g1_record`, `g2_live_markers`, `helpers/record_clip` đổi sang điều khiển bằng chấm. Bằng chứng ffmpeg: video quay sạch không có gì chen vào; video xuất có dấu + vòng cue, phóng to vào dấu, đoạn đứng yên được tua (75 s → 31 s).
- Còn lại / đã biết: lắc máy và cú chạm bị nuốt cần kiểm tay (Maestro không giả lập cảm biến); ở chế độ sạch không chụm hai ngón (chỉnh dấu trong editor); trợ năng "Auto-Guide" (lấy tên nút làm chữ bước) chưa làm vì rủi ro duyệt Play.

## [2026-10-26] G5 — Tiếng Anh
- `lib/l10n/app_en.arb` (đủ 100% khoá của bản tiếng Việt, test `l10n_test` kiểm khoá và placeholder) + `android/.../values-en/strings.xml` cho thanh nổi, khay dấu, thông báo.
- Ngôn ngữ theo hệ thống: vi hoặc en; ngôn ngữ khác → tiếng Việt (`localeListResolutionCallback`). Không có công tắc ngôn ngữ trong app (native và Flutter luôn cùng ngôn ngữ).
- `docs/PLAY_STORE.md` có thêm bản mô tả tiếng Anh. Còn lại: ảnh cửa hàng tiếng Anh, người bản ngữ đọc lại bản dịch.
- Test Dart: 61.

## [2026-10-26] G4 — Hoàn thiện & phát hành
- **Biểu tượng**: vẽ bằng code từ token (chấm tally đỏ + vòng cue vàng trên nền ink), adaptive + monochrome + legacy; ảnh cửa hàng `store/icon_512.png`, `store/feature_1024x500.png` (`flutter test tool/make_icons_test.dart`).
- **Onboarding** 3 trang (ý tưởng có demo dấu thật, 3 bước chỉ điểm, quyền) + xem lại ở Cài đặt → Hướng dẫn. **Quyền và pin** (overlay/micro/thông báo/tối ưu pin) tự cập nhật khi quay lại app. **Quyền riêng tư**, **Giới thiệu** trong app. Quyền runtime đi qua `PermissionsGateway` (giả được trong test).
- **Release**: R8 + shrink resources, `proguard-rules.pro`, cấu hình ký qua `android/key.properties` (không commit), `flutter build apk --release` chạy được (55 MB; AAB tách ABI nhỏ hơn).
- **Tài liệu**: `DESIGN.md` + `.impeccable/design.json` (Impeccable), `PRODUCT.md`, `docs/PLAY_STORE.md` (listing, khai báo quyền, Data safety, checklist), `docs/PRIVACY.md`, `docs/HANDOVER.md`, `README.md`.
- Theme: nút viền dùng chữ on-surface (đỏ chỉ cho quay).
- Test: Dart 53, JUnit 3 lớp, Maestro 11 flow + `scripts/run_suite.ps1` (chạy trên bản release).

## [2026-10-26] G3 — Trình chỉnh sửa
- **Mô hình dự án** thuần Dart (`edit_project.dart`, có test): đoạn (cắt/tách/xoá/đổi chỗ/tốc độ 0,5–3×), dấu, chữ, khối che, phóng to. Thời gian lớp phủ lưu theo **thời gian gốc**; timeline hiển thị theo **thời gian video đã cắt** (`sourceToOut`/`outToSource`).
- **Dấu có "báo trước" tự động**: thêm dấu tại đầu phát = thời điểm bấm; vòng cue bắt đầu sớm 0,5 s (đoạn gạch vàng trên timeline). Kéo/chụm trên khung xem trước để di chuyển, đổi cỡ, xoay.
- **Xem trước = đúng thứ được xuất**: dấu/chữ/khối che vẽ bằng cùng bitmap native (`renderMarker/renderText/renderCover`), thời gian dùng cùng `MarkerAnim`/`ZoomMath`.
- **Timeline** (`editor_timeline.dart`): đầu phát giữ giữa, kéo để tua, chụm để thu phóng, chọn clip rồi kéo thân/hai đầu để dời/cắt bớt; nhãn trợ năng tóm tắt số đoạn/dấu/chữ/che/phóng.
- **Xuất** (Media3 Transformer 1.9, `export/`): thứ tự hiệu ứng = (khối che + dấu) → phóng to (dấu bị phóng theo nền) → chữ (không bị phóng) → tốc độ. H.264 + AAC, mã hoá dọc (không cờ xoay), chất lượng Gốc/1080p/720p/480p, tiến độ + huỷ. **GIF** (bộ mã hoá tự viết, bảng màu median-cut, ≤300 khung, 10 fps, rộng 480). **Ghép video** từ Thư viện (chọn nhiều, theo thứ tự chọn).
- **Lưu dự án** (sqflite, tự lưu sau 0,5 s): thoát giữa chừng không mất; "Làm lại từ đầu" (hoàn tác được).
- Lỗi thật đã sửa nhờ test máy thật: (1) thời gian effect trong Composition là của cả chuỗi → dùng `ItemClock` mốc khung đầu của từng đoạn; (2) Media3 vẽ overlay theo kích thước điểm ảnh gốc, không nhân thêm tỉ lệ khung; (3) thanh "Đã lưu…" che nút Bắt đầu quay / thanh công cụ; (4) sự kiện "đã lưu" gửi trước khi dịch vụ về trạng thái rảnh.
- Test: Dart 49 (model, controller, zoom math, thời gian dấu, UI); JUnit `MarkerAnimTest`, `ZoomMathTest`, `ItemClockTest`; Maestro `g3_editor`, `g3_gif`, `g3_join`, `g3_project`. Bằng chứng ffmpeg: khung xuất có khối che, chữ có viền, dấu + vòng cue, phóng to; GIF 41 khung 480×1066; ghép = tổng thời lượng.
- Còn lại / đã biết: khối che là khối đặc (Media3 không có làm mờ theo vùng); xuất chạy trong Activity (chưa là dịch vụ nền).

## [2026-10-26] G2 — Dấu đánh dấu khi quay
- **Bộ vẽ duy nhất** `android/.../marker/MarkerRenderer.kt`: ngón tay, chạm (gợn nước), mũi tên, vòng tròn, khung, bút (làm mượt), số bước. Mọi hình có viền tương phản ngược sáng (halo) để đọc được trên nền sáng lẫn tối; đơn vị `u` = chiều rộng khung / 360 nên cùng một dấu ở mọi độ phân giải. Dùng chung cho: lớp phủ lúc quay, xem trước trong app (`renderMarker` → PNG) và xuất video (G3).
- **Cue → Take** (`MarkerAnim.kt` ↔ `marker_timing.dart`, chung bộ vector test Dart + JUnit): vòng vàng co dần vào đích 500 ms (dấu mờ), rồi dấu đặc + nhịp nhấn, giữ, mờ dần.
- **Chế độ chỉ điểm** (`MarkerLayer.kt`): cửa sổ phủ toàn màn hình, mặc định xuyên chạm; bật chế độ chỉ điểm thì bắt chạm để đặt dấu (chạm = đặt, kéo = mũi tên/khung/bút, chụm hai ngón = đổi cỡ/xoay). Thoát chế độ (tự động sau ~0,9 s, tuỳ chọn) thì bắt đầu đếm "giữ dấu" rồi mới mờ — người dùng bấm thật vào đích khi người xem đã biết nhìn đâu.
- **Khay công cụ** (`MarkerTray.kt`) dưới thanh nổi: 7 công cụ, 7 màu, 3 độ dày, Hoàn tác dấu, Xoá hết dấu; mục tiêu ≥ 44 dp, có nhãn trợ năng.
- Cài đặt → **Dấu đánh dấu** (`marker_settings_screen.dart`): xem thử bằng đúng bộ vẽ native trên nền sáng/tối, công cụ mặc định, màu, độ dày, cỡ/xoay/độ trong (xem thử), thời gian giữ dấu, tự thoát. `MarkerInspector` dùng lại ở trình chỉnh sửa.
- Sheet cấu hình quay: nút **Khôi phục mặc định**; id ngữ nghĩa cho chip (`res_*`, `fps_*`, …).
- Test: Dart 21 (gồm `marker_timing_test`), JUnit `MarkerAnimTest` (`gradlew :app:testDebugUnitTest`), Maestro `g2_marker_gallery`, `g2_live_markers` PASS. Bằng chứng: ffmpeg lưới khung hình cho thấy mũi tên hiện trước khi trang "Vị trí" mở.
- Chưa tự động hoá được: chụm hai ngón để đổi cỡ/xoay (Maestro không giả lập đa chạm) — kiểm tay.

## [2026-10-26] G1 — Quay ổn định
- Pipeline quay bằng MediaCodec + MediaMuxer (`android/.../capture/RecordingSession.kt`): H.264 từ VirtualDisplay, AAC 48 kHz (micro và/hoặc âm thanh hệ thống, trộn PCM), một file MP4. Tạm dừng = bỏ video tới key frame kế + ngừng đếm mẫu audio → hai track luôn khớp.
- `RecorderService` (foreground `mediaProjection|microphone`), thông báo có Tạm dừng/Tiếp tục/Dừng, kiểm tra dung lượng (dừng êm khi < 60 MB), lưu MediaStore `Movies/E Screen Recorder`.
- Overlay gốc: thanh điều khiển nổi (kéo, thu gọn, hiện thời gian tabular, nhãn trợ năng) và đếm ngược 3·2·1 (gỡ trước khung hình đầu). Tắt thanh nổi/đếm ngược → điều khiển bằng thông báo.
- Android 14+: `MediaProjectionConfig.createConfigForDefaultDisplay()` (không dùng chọn một app).
- Kích thước lấy từ `maximumWindowMetrics` (đủ cả thanh điều hướng), thu nhỏ đều hai cạnh theo giới hạn encoder → không méo tỉ lệ.
- Flutter: màn Quay (tally rim, thẻ cấu hình, danh sách gần đây), sheet cấu hình (độ phân giải, fps, chất lượng, âm thanh, đếm ngược, thanh nổi), Thư viện (xem, chia sẻ, đổi tên, xoá có xác nhận), trình phát.
- Theme: đỏ tally chỉ cho quay/hành động chính; chọn lựa/điều hướng dùng cyan "key".
- Test: 14 test Dart; Maestro `g1_record`, `g1_library`, `g1_no_bar` PASS trên Oppo CPH2325 (720x1600 → 720x1600 H.264 + AAC, ffprobe).
- Đã biết: thanh nổi và dấu vẽ lúc quay bị ghi vào video (không ẩn được); xoay màn hình giữa chừng không đổi cỡ video (v1).

## [2026-10-26] G0 — Nền móng
- Repo riêng `e_recorder`, app **E Screen Recorder**, package `com.huluca.escreenrecorder`, minSdk 29.
- Spike `FLAG_SECURE` (Oppo Android 13): cửa sổ nổi thường được ghi vào video; cửa sổ `FLAG_SECURE` hiện **ô đen**, không ẩn được → dấu lúc quay được in thẳng vào video.
- Hướng thiết kế Impeccable "Cue before cut" (tally red / cue amber / key cyan, Barlow); token ở `lib/theme/`, hợp đồng thiết kế ở `.impeccable/surfaces/`.
- Khung app: `AppShell` (Quay / Thư viện / Cài đặt), Riverpod, chọn giao diện Sáng/Tối/Hệ thống, l10n `vi` (ARB, `flutter gen-l10n`).
- Android: thêm plugin `org.jetbrains.kotlin.android`, `kotlin.incremental=false` (pub cache khác ổ đĩa).
- Test: `test/widget_test.dart` (2), Maestro `maestro/g0_smoke.yaml` PASS (Oppo CPH2325, Android 13).
