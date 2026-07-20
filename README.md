# 🛡️ Hệ Thống Giám Sát Dung Lượng & Inode (Case C06)

**Môn học:** Operating Systems (OSG203)  
**Nhóm thực hiện:** Tuấn Anh (Leader), Anh Tài, Như Ý.

## 🚀 Tính năng nổi bật
- **Giám sát thời gian thực:** Tự động kiểm tra dung lượng ổ đĩa (ngưỡng 80%) và Inode (ngưỡng 85%) định kỳ.
- **Truy vết tự động:** Sử dụng lệnh `find` và `awk` để tự động dò tìm các file/thư mục rác có kích thước lớn nhất.
- **Cảnh báo Telegram:** Đẩy thông báo khẩn cấp trực tiếp đến điện thoại quản trị viên kèm theo đường dẫn file thủ phạm.
- **Bảo trì log:** Tự động xoay vòng và nén nhật ký (Logrotate) sau mỗi 7 ngày.

## 🛠️ Hướng dẫn chạy thử nghiệm
Để chạy script này trên máy ảo Linux (CentOS/Ubuntu/Kali), thực hiện các lệnh sau:

1. Cấp quyền thực thi cho kịch bản:
   ```bash
   sudo chmod +x disk_monitor.sh

2. Khởi chạy kịch bản (Yêu cầu quyền root để quét toàn bộ hệ thống):
```bash
sudo ./disk_monitor.sh
```

3. Xem lại lịch sử nhật ký (Log):
```bash
/tmp/disk_usage_history.txt
```
4. hiện thị lại lịch sử chạy:
```bash
/tmp/user_disk_history/<username>.txt
```
