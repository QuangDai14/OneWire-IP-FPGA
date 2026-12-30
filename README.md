# onewire_ip · Master 1-Wire trên FPGA Arty A7-35T

**Đề tài 45** — `onewire_ip` – Master 1-Wire: reset/presence, ghi/đọc bit theo timing chuẩn.

| Thông tin | Chi tiết |
|---|---|
| Học phần | Thiết kế hệ thống nhúng |
| Sinh viên thực hiện | Đồng Quang Đại |
| Mã sinh viên | DT070106 |
| Giảng viên hướng dẫn | ThS. Nguyễn Thanh Ngọc |
| Công cụ | Vivado 2022.2, Vitis 2022.2, Arduino IDE |

MicroBlaze trên FPGA đọc nhiệt độ và độ ẩm từ DHT11 thông qua ESP32-S3. Khối `onewire_ip` đảm nhiệm việc kéo thấp, nhả dây và lấy mẫu đúng thời điểm. Chương trình C trên MicroBlaze ghép các bit thành byte, kiểm tra CRC-8 và in kết quả qua UART.

##  Demo Thực Nghiệm Phần Cứng 

https://github.com/user-attachments/assets/fad7899d-6ef1-4637-a7f1-64ec4ff702d9

### Bố cục hiển thị trong video
- **Phần cứng trên bàn:** Kit FPGA **Arty A7-35T** (Master `onewire_ip` ở chân `Pmod JA1 / G13`) ↔ dây `DQ` có điện trở kéo lên ngoài **`2.2 kΩ`** lên `3.3 V` + dây `GND` chung ↔ **ESP32-S3** (`GPIO 4` chế độ Open-Drain giả lập 1-Wire Slave chuẩn DS18B20) ↔ cảm biến **DHT11** (`GPIO 5`).
- **Cửa sổ bên trái màn hình (Arduino IDE – `COM8`, `115200 bps`):** Log phía **Slave (ESP32-S3)** hiển thị giá trị đọc từ DHT11 (`[DHT11] OK`) và các lệnh 1-Wire nhận được từ FPGA (`0x33`, `0x44`, `0xBE`).
- **Cửa sổ bên phải màn hình (Vitis 2022.2 – `COM14`, `9600 bps`):** Log phía **Master (Arty A7-35T / MicroBlaze)** hiển thị kết quả giao tiếp qua Custom IP `onewire_ip_0` (`0x44A0_0000`).

### Các kịch bản kiểm thử trong video (Timeline)

| Mốc thời gian | Thao tác thực hiện | Mục đích kiểm chứng | Kết quả quan sát trên màn hình |
| :---: | :--- | :--- | :--- |
| **00:00 – 00:02** | Quay cận bộ mạch thực tế | Giới thiệu kết nối vật lý 1-Wire Open-Drain (`JA1`, `GND`, trở kéo lên `2.2 kΩ`, ESP32-S3, DHT11) | Nguồn và dây bus đấu nối hoàn chỉnh |
| **00:03 – 00:18** | Nhấn nút **RESET** trên Arty A7-35T và bôi xanh dòng kết quả | Kiểm tra trạng thái dây rảnh, xung **Reset/Presence**, lệnh `0x33` (**Read ROM 64-bit**) và kiểm tra **CRC-8** | Vitis in `Idle DQ line level: 1`, `ROM ID: 28 11 22 33 44 55 66 56 \| CRC: OK` |
| **00:19 – 00:40** | Chạm tay / tác động vào cảm biến **DHT11** | Kiểm chứng truyền nhận dữ liệu động thời gian thực qua chuỗi lệnh `0xCC → 0x44` (Convert) và `0xCC → 0xBE` (Read Scratchpad 9 byte) | Nhiệt độ & độ ẩm thay đổi đồng bộ trên cả 2 cửa sổ `COM8` và `COM14`, mọi khung đều **`CRC: OK`** |
| **00:41 – 00:59** | **Rút nóng dây dữ liệu `DQ`** | Chứng minh cơ chế phát hiện **Presence** hoạt động thật (không bị giả lập/fix cứng) | Vitis lập tức báo `No device detected! (Idle line=1)`; ESP32 ngừng nhận lệnh `0x44/0xBE` |
| **01:00 – 01:11** | **Cắm lại dây `DQ`** | Kiểm chứng khả năng tự đồng bộ và khôi phục truyền thông | Cả 2 cửa sổ tự động khôi phục đọc `Temp / Hum \| CRC: OK` ngay ở chu kỳ kế tiếp |

### Giải thích nhanh các dòng log trên Vitis Terminal (`COM14`)
- `Idle DQ line level: 1` → Thanh ghi `STATUS[3]` (`LINE_LVL`) xác nhận đường dây `DQ` đang được điện trở `2.2 kΩ` kéo lên mức logic `1` bình thường.
- `ROM ID: 28 11 22

**Kết quả trên phần cứng** — Arty A7-35T đã đọc được mã ROM `28 11 22 33 44 55 66 56` và nhận dữ liệu cảm biến với `CRC: OK`.

[Mô phỏng](#mo-phong) · [Đấu nối](#dau-noi) · [Chạy trên bo mạch](#chay-thuc-te) · [Thanh ghi](#thanh-ghi) · [Kết quả](#ket-qua)

## 1. Kiến trúc hệ thống

```mermaid
flowchart LR
    subgraph FPGA["Arty A7-35T · 100 MHz"]
        CPU["MicroBlaze"] <-->|AXI4-Lite| REG["4 thanh ghi"]
        REG <--> CORE["onewire_core"]
        CORE <--> BUF["IOBUF"]
    end
    BUF <-->|"DQ · JA1 / GPIO4"| ESP["ESP32-S3"]
    DHT["DHT11"] -->|GPIO5| ESP
    CPU -->|UART| PC["Máy tính"]
```

- **MicroBlaze** gửi từng lệnh reset, ghi bit hoặc đọc bit qua AXI4-Lite.
- **Lõi Verilog** dùng máy trạng thái hữu hạn gồm 9 trạng thái. Với clock 100 MHz, 100 chu kỳ tương ứng 1 µs.
- **ESP32-S3** đóng vai Slave 1-Wire, đọc DHT11 qua GPIO5 và trả về khung dữ liệu 9 byte. DHT11 kết nối trực tiếp với ESP32-S3.
- **Ứng dụng C** đọc nhiệt độ từ hai byte đầu, chia giá trị có dấu cho 16 để đổi sang °C. Đồ án dùng riêng byte thứ ba cho độ ẩm (%). Đây là quy ước mở rộng của đồ án khi mô phỏng giao tiếp kiểu DS18B20.

## 2. Mã nguồn

| Thành phần | Nội dung |
|---|---|
| [IP đóng gói](hardware/onewire_ip_1_0/) | `component.xml`, giao tiếp AXI4-Lite, IOBUF và trình điều khiển IP |
| [Lõi 1-Wire](hardware/onewire_ip_1_0/src/onewire_core.v) | Bộ đếm thời gian, máy trạng thái và lấy mẫu DQ |
| [Block Design](hardware/design_1.bd) · [Ràng buộc chân](hardware/onewire_pins.xdc) | Hệ thống MicroBlaze và chân DQ |
| [Mô phỏng](simulation/) | Hai testbench tự kiểm tra cho lõi và toàn bộ IP |
| [Ứng dụng MicroBlaze](software/) | `main.c`, `onewire.c`, `onewire.h` và `lscript.ld` |
| [Chương trình ESP32-S3](esp32/esp32s3_ow_slave_dht11/esp32s3_ow_slave_dht11.ino) | Xử lý lệnh 1-Wire, đọc DHT11 và tính CRC-8 |

<a id="mo-phong"></a>

## 3. Chạy mô phỏng trên Vivado

Có thể chạy cả hai testbench mà không cần kết nối bo mạch.

1. Tạo **RTL Project** trong Vivado 2022.2, chọn **Arty A7-35** hoặc linh kiện `xc7a35ticsg324-1L`.
2. Trong **Add Sources → Add or create design sources**, thêm ba file sau từ `hardware/onewire_ip_1_0/`.

   ```text
   src/onewire_core.v
   hdl/onewire_ip_v1_0_S00_AXI.v
   hdl/onewire_ip_v1_0.v
   ```

3. Chọn **Add or create simulation sources** và thêm hai file trong [simulation](simulation/).
4. Trong **Simulation Sources → sim_1**, nhấp phải vào testbench cần chạy và chọn **Set as Top**.
5. Chọn **Run Simulation → Run Behavioral Simulation**. Trong **Tcl Console**, nhập `run all` để chạy đến `$finish`. Nhấn **Zoom Fit** để xem toàn bộ dạng sóng.
6. Đóng phiên mô phỏng và lặp lại bước 4–5 với testbench còn lại.

| Testbench | Nội dung kiểm tra | Dấu hiệu đạt |
|---|---|---|
| [tb_onewire_core.v](simulation/tb_onewire_core.v) | Reset khi vắng/có Slave, ghi `0xA5`, đọc `0x3C` | 4 dòng `[PASS]`, không có `[FAIL]` |
| [tb_onewire_ip.v](simulation/tb_onewire_ip.v) | Thanh ghi sau reset, đọc/ghi TX_DATA, Presence, BUSY/DONE, ghi và đọc từng giá trị bit | `ALL 9 TESTS PASSED` |

**Cách đọc dạng sóng IP** — Xem `test_id` để xác định bài kiểm tra. Ví dụ, ở Test 4, khi `dq_t = 1` thì Master đã nhả dây. Nếu `slave_drive_low = 1` và `dq = 0`, chính Slave đang kéo thấp để báo có mặt. Khi lấy mẫu, Master ghi nhận `presence = 1`.

<a id="dau-noi"></a>

## 4. Đấu nối phần cứng

| Tín hiệu | Kết nối |
|---|---|
| DQ | Arty A7-35T **JA1 / G13** ↔ ESP32-S3 **GPIO4** |
| Điện trở kéo lên | **2,2 kΩ** giữa DQ và **3,3 V** |
| GND | Nối chung GND của Arty, ESP32-S3 và DHT11 |
| DATA của DHT11 | ESP32-S3 **GPIO5** |

Chân `dq_pin` dùng chuẩn `LVCMOS33`. Cả Master và Slave đều dùng ngõ ra cực máng hở (open-drain). Master cố định `dq_o = 0` và điều khiển IOBUF bằng `dq_t`. Khi `dq_t = 0`, Master kéo DQ xuống thấp. Khi `dq_t = 1`, Master nhả dây. Điện trở kéo DQ lên mức cao khi cả hai bên cùng nhả dây.

<a id="chay-thuc-te"></a>

## 5. Chạy trên bo mạch

Kho này chứa mã nguồn và Block Design. Cần tạo lại dự án Vivado, bitstream và nền tảng Vitis từ các file đó.

### ESP32-S3

1. Mở [sketch Arduino](esp32/esp32s3_ow_slave_dht11/esp32s3_ow_slave_dht11.ino) bằng Arduino IDE.
2. Chọn **ESP32S3 Dev Module**, bật **USB CDC On Boot** và chọn đúng cổng của bo mạch.
3. Nạp chương trình và mở Serial Monitor ở **115200 bps**. Kiểm tra thông báo `[DHT11] OK` để xác nhận ESP32-S3 đọc được cảm biến.

### Vivado 2022.2

1. Tạo dự án cho Arty A7-35T. Vào **Settings → IP → Repository** và thêm thư mục `hardware/onewire_ip_1_0` chứa `component.xml`.
2. Thêm `hardware/design_1.bd` vào **Design Sources** và `hardware/onewire_pins.xdc` vào **Constraints**.
3. Mở Block Design, kiểm tra `onewire_ip_0` trong **Address Editor** có địa chỉ nền `0x44A0_0000`, sau đó chạy **Validate Design**.
4. Tạo **Output Products** và **HDL Wrapper** cho `design_1`. Đặt `design_1_wrapper` làm top rồi chạy **Generate Bitstream**.
5. Chọn **File → Export → Export Hardware**, bật **Include bitstream** và xuất file `.xsa`.

### Vitis 2022.2

1. Tạo platform từ file `.xsa`, chọn `microblaze_0` và hệ điều hành `standalone`.
2. Tạo ứng dụng C trống, chép các file trong [software](software/) vào `src`. Kiểm tra `lscript.ld` phù hợp với bản đồ bộ nhớ nếu đã thay đổi Block Design.
3. Build platform và ứng dụng. Mở Serial Terminal của Arty ở **9600 bps**.
4. Nạp bitstream vào FPGA và chạy ứng dụng bằng **Run As → Launch Hardware (Single Application Debug)**.

Máy thử nghiệm dùng **COM14** cho Arty và **COM8** cho ESP32-S3. Số cổng có thể thay đổi trên máy khác.

<details>
<summary>Khắc phục lỗi biên dịch BSP trên Windows với Vitis 2022.2</summary>

Nếu gặp `cc1.exe: fatal error: *.c: Invalid argument`, mở file `libsrc/onewire_ip_v1_0/src/Makefile` trong BSP do Vitis tạo. Thay ba dòng khai báo tương ứng bằng đoạn sau rồi build lại BSP.

```makefile
INCLUDEFILES=$(wildcard *.h)
LIBSOURCES=$(wildcard *.c)
OUTS = $(addsuffix .o, $(basename $(wildcard *.c)))
```

Khi tạo lại BSP, Vitis có thể ghi đè bản sửa này.

</details>

<a id="thanh-ghi"></a>

## 6. Điều khiển IP qua AXI4-Lite

Địa chỉ nền của IP là `0x44A0_0000`. Mỗi thanh ghi rộng 32 bit nên hai địa chỉ liên tiếp cách nhau 4 byte.

| Thanh ghi | Offset | Chức năng |
|---|---|---|
| `CTRL` | `0x00` | Bit 3 phát lệnh START, bit [1:0] chọn thao tác |
| `STATUS` | `0x04` | Bit 3 LINE_LVL, bit 2 PRESENCE, bit 1 DONE, bit 0 BUSY |
| `TX_DATA` | `0x08` | Bit 0 chứa dữ liệu cần gửi |
| `RX_DATA` | `0x0C` | Bit 0 chứa dữ liệu vừa đọc |

Ví dụ, để **ghi bit 1**, MicroBlaze ghi `1` vào `TX_DATA`, sau đó ghi `0x09` vào `CTRL`. Ghi riêng `TX_DATA` chỉ chuẩn bị dữ liệu. Lệnh START mới kích hoạt giao tiếp trên DQ. Xem cách ghép 8 bit theo thứ tự bit thấp trước trong [onewire.c](software/onewire.c).

| Thao tác | Ghi vào CTRL | Thời gian Master kéo thấp | Sau khi nhả DQ |
|---|---|---|---|
| Reset | `0x08` | 480 µs | Chờ 70 µs để kiểm tra Presence, hồi phục 410 µs |
| Ghi bit 1 | `0x09` | 6 µs | Nhả 64 µs |
| Ghi bit 0 | `0x09` | 60 µs | Nhả 10 µs |
| Đọc bit | `0x0A` | 4 µs | Chờ 9 µs, lấy mẫu tại mốc 13 µs tính từ đầu khe đọc, hồi phục 57 µs |

<a id="ket-qua"></a>

## 7. Kết quả kiểm chứng

### Trên bo mạch

Khi khởi động, [ứng dụng MicroBlaze](software/main.c) gửi Read ROM (`0x33`) và kiểm tra CRC-8 của 7 byte đầu. Kết quả ghi nhận qua UART gồm hai dòng sau.

```text
Idle DQ line level: 1
ROM ID: 28 11 22 33 44 55 66 56 | CRC: OK
```

Trong vòng lặp, ứng dụng gửi Skip ROM và Convert T (`0xCC 0x44`), chờ 750 ms, reset lại bus rồi gửi Skip ROM và Read Scratchpad (`0xCC 0xBE`). MicroBlaze đọc 9 byte và so sánh CRC-8 của 8 byte đầu với byte cuối.

Khi ngắt dây JA1, ứng dụng báo `No device detected! (Idle line=1)`. Điện trở vẫn kéo DQ lên mức cao nhưng Master không nhận được xung Presence.

> **Lưu ý khi kiểm tra cảm biến** — `CRC: OK` xác nhận dữ liệu nhận được khớp với CRC của khung truyền. Để xác nhận DHT11 vừa cập nhật số đo, hãy xem thêm nhật ký `[DHT11] OK` trên ESP32-S3.

### Tài nguyên và định thời

Số liệu dưới đây áp dụng cho **toàn bộ hệ thống MicroBlaze trên Arty A7-35T** sau triển khai trong Vivado.

| Chỉ tiêu | Kết quả |
|---|---:|
| Tần số clock | 100 MHz |
| LUT | 1.496 |
| Flip-flop (FF) | 1.444 |
| Độ dư thời gian thiết lập nhỏ nhất (WNS) | +1,851 ns |
| Công suất ước tính | 0,185 W |
| Số kết nối định tuyến thất bại | 0 |
