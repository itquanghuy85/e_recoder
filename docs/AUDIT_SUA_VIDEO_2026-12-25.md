# Audit phần sửa video 25/12/2026

Hai chuyên gia đọc code độc lập: một về thao tác, một về độ đúng của video xuất. Test: `test/audit_edit_test.dart`, `RegionMathTest`, `ItemClockTest`.

## Đã sửa

1. **Riêng tư** – Khối che (đặc, làm mờ, ô vuông) hở trong video xuất: mờ dần 120 ms ở hai đầu, hở suốt đoạn đứng hình nằm đúng mốc đầu/cuối, trong khi xem trước vẽ kín. Giờ che 100% từ khung đang hiện ở mốc đầu tới hết mốc cuối. `RegionFx.kt`, `Exporter.kt`
2. **Riêng tư** – Sau vết cắt ở đoạn đứng yên, dấu, chữ và khối che chạy trễ vì khung đầu đến muộn. Giờ đọc giờ khung thật (`FrameTimes.kt`) và bù vào.
3. Bấm dựng lại làm đoạn dừng nhân đôi → dùng lại đoạn đang có.
4. Tắt, xoá, dời dấu tự động mà đoạn dừng, phóng to, chữ "Bước N" ở lại → đi cùng dấu, một bước hoàn tác. Thứ dùng chung với dấu khác thì giữ.
5. Dời đoạn dừng đi xa bị cụt còn 1,5 giây hoặc mất hẳn.
6. Đổi loại dấu làm mất cỡ dấu.
7. Chữ và hình vẽ bị dựng lại cho từng đoạn khi xuất (tốn bộ nhớ) → dùng chung.
8. Huỷ từ thông báo mà app vẫn hiện "đang xuất".
9. Gõ chữ không hoàn tác riêng được → mỗi lượt gõ là một bước.
10. Chữ thêm trên đoạn tua nhanh hiện quá ngắn → 3 giây tính theo video thành phẩm.
11. Hết dung lượng chỉ biết sau khi xuất xong → báo trước khi xuất.
12. Đồng hồ và giờ của dấu cùng một dạng, có phần mười giây.

## Đã thêm

- Cắt: "Chọn một khoảng, từ đây…" rồi Xoá, Tua nhanh 4×, Tắt tiếng.
- Chữ, Che vùng, Phóng to, Chèn hình: "Bắt đầu tại vạch", "Kết thúc tại vạch".
- Dấu: "Phóng to vào dấu này".
- Nhạc: "Bỏ đoạn đầu bài".

## Bằng chứng

- `RUNTIME_VERIFIED` (CPH2237): video 37 đoạn, che từ đầu tới cuối, xuất 480p: 1.874/1.874 khung có khối che. Khối che 1 giây cuối hiện ở 72,094 s (dự kiến 72,1).
- `RUNTIME_VERIFIED`: 16 trong 18 vết cắt so được, khung đầu đến muộn 5–219 ms, khớp số tính từ tệp gốc tới từng ms.
- `RUNTIME_VERIFIED`: chọn khoảng 00:26,4–00:38,1 rồi Xoá: 01:13 → 01:01, Hoàn tác trả đủ 37 đoạn.
- `TEST_VERIFIED`: Flutter 633 đạt, Kotlin 169 đạt, analyze sạch. "Phóng to vào dấu này", tại vạch, "Bỏ đoạn đầu bài", Huỷ từ thông báo: chỉ có test, chưa thử trên máy.

## Chưa làm

- Khối cùng loại, trùng giờ còn đè nhau trên dòng thời gian (vừa).
- Ảnh nhỏ trên dải video (lớn).
- Đoạn đứng yên chỉ có khoảng 2 hình/giây nên dấu và phóng to có thể giật khi xuất; cần bộ lấp khung 30 hình/giây (vừa–lớn).
- Giọng đọc và hình trong hình neo theo giờ thành phẩm, cắt đoạn trước đó thì lệch nội dung (vừa).
- Nghi vấn: đoạn cực ngắn không chứa khung nào khi xuất.

Không nên làm: tự đổi khung 9:16 bám theo dấu, thêm nhiều hiệu ứng, tự xoá từ đệm.

## Dấu tự động nằm sai chỗ (điều tra và sửa 25–26/12/2026)

Người dùng báo: quay sạch xong, chạm một nơi mà dấu chỉ một nơi khác.

| # | Nguyên nhân | Sửa |
|---|---|---|
| A | Nút "Tìm lần chạm và đặt dấu" đoán chỗ: lần chạm không thấy chấm bị đặt giữa màn hình, chồng lên dấu đúng | Chỉ đặt dấu khi thấy chấm; thay dấu tự động cũ (không nhân đôi), giữ kiểu dấu; không thấy chấm nào thì giữ nguyên và báo lý do |
| B | Vuốt bắt đầu ngay trước khi trang đổi (58 ms) bị coi là chạm | `TouchScan.dotOnNewPage` |
| C | Vòng báo trước của lần chạm kế tiếp hiện đè lên trang cũ | `MarkerItem.cueHideMs`: chờ trang mới đứng yên 250 ms (xem trước và xuất giống nhau) |
| D | Ngón tay vuốt ngay từ khung đầu tiên: khung mốc đã có sẵn chấm, app tưởng ngón đã nhấc nên coi là chạm | `TouchScan.beforeDot` lấy khung mốc từ trước khi chạm |
| E | Video cũ (không lưu thời điểm chạm) phải quét từng hình, hơn 6 phút cho video 66 giây | `TouchScan.dotTouches` đọc một lượt; bỏ lượt dò thanh điều hướng thừa; bỏ cú bấm Dừng và chỗ ngón tay dừng cuối cú vuốt |

Dự án mới lưu thêm `heardMs` (thời điểm chạm đã nghe) và `tapsShown` (lúc quay có bật "Hiển thị lần chạm" không).

**Kiểm chứng**

- `TEST_VERIFIED`: Flutter 635 đạt, Kotlin 175 đạt, analyze sạch. Test cho D hỏng khi bỏ bản sửa, đạt khi có.
- `RUNTIME_VERIFIED` trên CPH2237 (Android của Oppo):
  - Quay mới 28 giây bằng `uinput`, 8 chạm (cách nhau 1–1,4 giây) và 3 vuốt. Trước khi sửa D: 9 dấu, dấu 7 là cú vuốt. Bản cuối, bấm nút tìm lại: 8 dấu, 36 giây.
  - Video cũ `203301` (66 giây): 23 chạm, 23 dấu, bấm hai lần không nhân đôi; 95 giây.
- Bộ dò chạy trên máy tính với hình của 3 video thật: 8 chạm/3 vuốt, 23/2, 14/5 (video A55 `204448`, cú vuốt 36,18 giây nay là vuốt).
- `NOT RUN`: bản cuối chưa quay lại từ đầu rồi xuất (đã bấm tìm lại trên video quay sẵn); A55 chỉ cài, chưa thao tác; Galaxy S25 Ultra, Z Fold, xoay/gập máy khi đang quay, chỉ quay một ứng dụng, hai ngón tay, tạm dừng rồi quay tiếp.

**Lưu ý khi thử:** `adb shell input tap/swipe` KHÔNG làm Android vẽ chấm "Hiển thị lần chạm"; phải dùng `uinput` hoặc ngón tay thật.
Dự án thử của video `203301` trên CPH2237 đã bị lần thử này thay: từ 37 đoạn, 23 phóng to thành 47 đoạn, 18 phóng to (vẫn 23 dấu); video gốc còn nguyên.

### Bổ sung 26/12: "bấm Thêm mà dấu ở tab Home" (thanh dưới app Quản Lý Shop)

- **Lỗi tìm thấy (F):** dấu chỉ nhường chỗ cho lần chạm kế tiếp nếu lần đó CÓ dấu. Khi lần sau không thấy chấm hoặc là cú vuốt, dấu cũ còn đứng tới 2,5 giây, đè lên lúc ngón tay bấm chỗ khác. Sửa: `AutoDirector.tapHoldMs(all:)` tắt dấu cũ trước mọi lần chạm kế tiếp.
- `TEST_VERIFIED`: test mới hỏng khi chưa sửa (dấu tới 7800 ms, lần chạm kế 6400 ms), đạt khi đã sửa. Flutter 636 đạt.
- **Đã loại trừ trên hình thật:** 9 bản quay A55 và 1 bản đổi tab liên tục trên CPH2237 (11/11 lần đổi tab đúng); bỏ bớt 40–260 ms khung ngay sau lần chạm trên 6 video thì bộ dò bỏ dấu, không nhầm sang tab khác.
- **Chưa tái hiện được** đúng video người dùng gặp: chưa biết video nào, máy nào. Các bản quay hiện có trên hai máy Oppo không có tab "Thêm".
- `RUNTIME_VERIFIED` (CPH2237, bản cuối, trong Cài đặt): 2 lần chạm nghe được, 1 thấy chấm; dấu của lần đầu tắt sớm, không đứng lại đủ 2,5 giây. Chưa đo chính xác thời điểm tắt so với lần chạm thứ hai; chưa thử trong app Quản Lý Shop.

### Nguyên nhân gốc trên Z Fold (26/12): quay "một ứng dụng"

Video người dùng báo lỗi: `ESR_20261225_223112` (Z Fold8 Ultra, app Quản Lý Shop, bản app cũ).

1. Hộp chia sẻ của Android 14+ mặc định "Chia sẻ một ứng dụng". Quay kiểu này video chỉ có app đó, KHÔNG có chấm "Hiển thị lần chạm" dù tuỳ chọn đang bật.
2. Không có chấm thật, bộ dò bám vào thứ giống chấm: bấm "Thêm" thì bảng trong suốt trượt lên, ô sáng của tab đang chọn nhạt đi giống chấm hiện ra nên dấu rơi vào "Trang chủ"; con trỏ nhấp nháy trong ô tìm kiếm cũng vậy.

**Sửa (`TouchScan`):** `isFinger` (chấm phải còn thấy trên trang chưa đổi; khớp dưới 0,75 thì bỏ, trừ sát mép), `trusted` (dưới 40% lần chạm có chấm thì coi như video không có chấm; kiểu dò lỏng chỉ dùng khi máy không vẽ chấm chuẩn), `_dotsMissing` cho dự án cũ, câu báo nhắc chọn toàn màn hình.

- `TEST_VERIFIED` trên hình thật: video lỗi từ 3 dấu sai còn 0; 6 video khác giữ đủ 98 lần chạm và 22 cú vuốt.
- `RUNTIME_VERIFIED` (Z Fold, bản mới): quay một ứng dụng, chuyển tab trong Quản Lý Shop (7 lần chạm, 3 lần quay lại): nghe 10, đặt 0 dấu, không còn dấu sai.
- `RUNTIME_VERIFIED` (Z Fold màn ngoài, bản dò mới): cùng kịch bản, quay toàn màn hình: nghe 10, đặt 7 dấu. Xem hình video đã xuất: 7/7 dấu đúng tab (Thêm, Bán hàng, Thêm, Sửa chữa, Kho, Thêm, Trang chủ); 3 lần quay lại không có dấu.
- `NOT RUN`: câu báo mới chưa xem trên máy; chưa chạy lại video A55 với luật mới; màn trong của Z Fold.

### Quay sạch: tab đầu "bấm có rung nhưng không ăn", dấu sai (26/12, người dùng báo)

**Nguyên nhân (`CODE_OBSERVED`):** quay sạch luôn đặt một ô ẩn 56 dp ở góc dưới trái (`HotCorner`, có từ kiểu đánh dấu tay cũ), kể cả "Tự động sau khi quay" và "Không dấu"; trong app không có chỗ tắt.

1. Bấm tab đầu (Trang chủ) trúng ô ẩn: máy rung, app bên dưới không nhận.
2. Lần chạm kế tiếp (Bán hàng) bị lớp dấu nuốt: máy rung, app không nhận, và ghi thành một dấu ở chỗ không có gì xảy ra.
3. Từ lần sau nữa mới bấm được.

**Sửa:** bỏ `HotCorner` và `ShakeDetector` (lắc máy cũng bắt lần chạm kế tiếp). Chỉ nút "Đánh dấu" trong thông báo còn bắt một lần chạm. Bỏ câu hướng dẫn "chạm vùng ẩn" và kịch bản `g6_clean_mode`.

- `TEST_VERIFIED`: `CleanModeTouchesTest` mới; Flutter 637, Kotlin 180 đạt; analyze sạch.
- **Đính chính:** lần quay toàn màn hình "7/7 dấu đúng tab" ở trên chỉ đúng về chỗ đặt dấu. Trong chính video đó, bấm "Trang chủ" ở cuối app KHÔNG đổi tab (vẫn ở Kho): đó là lỗi này, lúc ấy đã bỏ sót.
- `RUNTIME_VERIFIED` (Z Fold, màn ngoài, bản cuối, quay toàn màn hình): Trang chủ, Bán hàng, Sửa chữa, Trang chủ, Kho, Thêm, (quay lại), Bán hàng, Trang chủ: 8/8 dấu đúng tab, 8/8 lần tab đổi thật.

### "Có lúc không thấy nhận dấu" (video người dùng `ESR_20261226_225314`, toàn màn hình)

**Nguyên nhân:** chấm chạm của One UI khác chấm Android gốc: ruột trắng đều 60%, viền xanh gần đặc dày 1 dp. Trên nền trắng chỉ còn cái viền, mẫu cũ của `TouchDot` không khớp nên bỏ (thẻ, menu, nút X, ⋯). Đã loại trừ giả thuyết "chấm hiện dần qua nhiều khung 120 hình/giây": so với khung cách 25-60 ms không thêm được lần nào.

**Sửa:** `TouchDot` có thêm mẫu One UI (đo trên nền trắng, xanh, chữ). `scrolledAtOnce`: chấm còn đứng yên thì bàn phím trượt xuống không phải là vuốt (bấm "Xác nhận" bị coi là vuốt).

- `TEST_VERIFIED` với hình của 7 video Z Fold (đếm bằng bộ dò chạy trên máy tính): `225314` 7 -> 17 lần chạm có chỗ; `012940` 20 -> 31; ba video có chấm khác không đổi, `213506` thêm một cú vuốt; `223112` (một ứng dụng) vẫn 0. Kotlin 184 đạt.
- `NOT RUN`: máy Samsung khác (S25 Ultra), màn trong Z Fold với bản mới, chưa bấm tìm lại trên video cũ ngay trong app.
