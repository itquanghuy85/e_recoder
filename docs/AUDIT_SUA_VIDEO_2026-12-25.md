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
