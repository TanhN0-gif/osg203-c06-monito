#!/bin/bash

# ==============================================================================
# BÀI TẬP CASE C06: HỆ THỐNG GIÁM SÁT DUNG LƯỢNG, INODE VÀ TỰ ĐỘNG KHẮC PHỤC
# Phiên bản: Tích hợp Quét Top Thư Mục Chiếm Inode Tốc Độ Cao & Auto-Healing
# Nhóm thực hiện: Võ Nguyễn Anh Tài, Tuấn Anh, Như Ý
# ==============================================================================

# Ép hệ thống hiểu dấu chấm . là dấu thập phân chuẩn quốc tế để tránh lỗi printf
export LC_NUMERIC=C

# 1. CẤU HÌNH THÔNG SỐ VÀ CÁC NGƯỠNG BÁO ĐỘNG
LOG_FILE="/var/log/disk_monitor.log"
TELEGRAM_TOKEN="8703825595:AAHxL6mYuyouwCnWh_CTl2qm5_pvwk98rtY"
CHAT_ID="8726847555"

USER_ALERT_THRESHOLD_PCT=75
SYS_ALERT_THRESHOLD_PCT=50
DISK_LIMIT_PCT=80
INODE_LIMIT_PCT=85
ANOMALY_THRESHOLD_MB_PER_MIN=100
USER_QUOTA_GB=10

USER_HISTORY_DIR="/tmp/user_disk_history"
SYS_HISTORY_FILE="/tmp/disk_usage_history.txt"
mkdir -p "$USER_HISTORY_DIR"

CURRENT_TIME=$(date "+%H:%M") 
CURRENT_DATE_TIME=$(date "+%Y-%m-%d %H:%M:%S")

# Hàm bắn Telegram
send_telegram() {
    local message="$1"
    curl -s --connect-timeout 15 -X POST "https://api.telegram.org/bot${TELEGRAM_TOKEN}/sendMessage" \
        --data-urlencode "chat_id=${CHAT_ID}" \
        --data-urlencode "text=${message}" \
        -d "parse_mode=Markdown" > /dev/null 2>&1
}

# Hàm đổi giờ thập phân sang "X giờ Y phút"
convert_to_hours_mins() {
    local hours_decimal="$1"
    if (( $(echo "$hours_decimal <= 0" | bc -l) )); then
        echo "0 phút"; return
    fi
    # Sử dụng awk để làm tròn số thực thành số nguyên an toàn
    local total_minutes=$(awk -v h="$hours_decimal" 'BEGIN {print int(h * 60 + 0.5)}')
    if [ "$total_minutes" -lt 60 ]; then
        echo "${total_minutes} phút"
    else
        local hrs=$(( total_minutes / 60 ))
        local mins=$(( total_minutes % 60 ))
        [ "$mins" -eq 0 ] && echo "${hrs} giờ" || echo "${hrs} giờ ${mins} phút"
    fi
}

# Hàm lọc bỏ hoàn toàn các ký tự lạ tránh lỗi syntax của bc
format_float() {
    local val="$1"
    val=$(echo "$val" | grep -oE '[-]?[0-9]*\.?[0-9]+' | head -n 1)
    if [ -z "$val" ]; then
        echo "0"
    elif [[ "$val" == .* ]]; then 
        echo "0$val"
    elif [[ "$val" == -.* ]]; then 
        echo "-0${val#-}"
    else 
        echo "$val"
    fi
}

# Hàm đọc file lịch sử an toàn (Đã sửa: Chống hiển thị 0 MB khi thiếu dòng lịch sử khi chạy Lab)
read_history() {
    local file="$1"
    local line="$2"
    local val="0"
    if [ -f "$file" ]; then
        local total_lines=$(wc -l < "$file")
        if [ "$total_lines" -ge "$line" ]; then
            val=$(sed -n "${line}p" "$file" | xargs)
        else
            # Nếu chưa tích lũy đủ số dòng (ví dụ 12 dòng cho 1h), lấy dòng cuối cùng (mốc cũ nhất)
            val=$(tail -n 1 "$file" | xargs)
        fi
    fi
    echo $(format_float "$val")
}

# Hàm đẩy dữ liệu xoay vòng (Ring Buffer 12 dòng)
update_history_file() {
    local file_path="$1"
    local new_val="$2"
    if [ -f "$file_path" ]; then
        (echo "$new_val"; cat "$file_path") | head -n 12 > "${file_path}.tmp"
        mv "${file_path}.tmp" "$file_path"
    else
        echo "$new_val" > "$file_path"
    fi
}

# --- PHẦN I: KHỞI TẠO TIÊU ĐỀ DASHBOARD ---
DASHBOARD_TEXT="📊 *HỆ THỐNG GIÁM SÁT DUNG LƯỢNG SMART-QUOTA*

\`\`\`
$(printf "%-14s %-10s %-10s" "User" "Used" "Quota")
------------------------------------"

USER_REPORTS=""
ANY_USER_EXCEEDED=false
ANOMALY_USER_LIST=""
ANY_ANOMALY_DETECTED=false

# --- PHẦN II: DUYỆT USER & KIỂM TRA ĐIỀU KIỆN CẢNH BÁO ---
while read -r USERNAME; do
    # Tính dung lượng thực tế user đang dùng
    USER_USED_KB=$(find /home /tmp -user "$USERNAME" -type f -exec du -k {} + 2>/dev/null | awk '{s+=$1} END {print s}')
    if [ -z "$USER_USED_KB" ]; then USER_USED_KB=0; fi
    
    USER_USED_GB=$(echo "scale=2; $USER_USED_KB / 1024 / 1024" | bc -l)
    USER_USED_GB=$(format_float "$USER_USED_GB")
    
    # Sử dụng awk làm tròn thay cho printf để tránh lỗi Locale
    USER_PCT=$(awk -v used="$USER_USED_GB" -v quota="$USER_QUOTA_GB" 'BEGIN {print int((used * 100 / quota) + 0.5)}')
    
    USER_HIST_FILE="${USER_HISTORY_DIR}/${USERNAME}.txt"
    GB_NOW="$USER_USED_GB"
    
    GB_20_MIN_AGO=$(read_history "$USER_HIST_FILE" 4)
    GB_60_MIN_AGO=$(read_history "$USER_HIST_FILE" 12)
    
    # Tính tốc độ 1h
    USER_DIFF_1H=$(echo "$GB_NOW - $GB_60_MIN_AGO" | bc -l)
    USER_DIFF_1H=$(format_float "$USER_DIFF_1H")
    
    USER_SPEED_TEXT="0 MB/giờ"
    USER_PREDICTION_TEXT="Còn hơn 30 ngày nữa (Dữ liệu ổn định)."
    
    if (( $(echo "$USER_DIFF_1H > 0" | bc -l) )); then
        if (( $(echo "$USER_DIFF_1H < 1" | bc -l) )); then
            # Sử dụng awk làm tròn thay cho printf để tránh lỗi Locale
            USER_SPEED_MB=$(awk -v diff="$USER_DIFF_1H" 'BEGIN {print int(diff * 1024 + 0.5)}')
            USER_SPEED_TEXT="${USER_SPEED_MB} MB/giờ"
        else
            USER_SPEED_TEXT="$(printf "%.2f" "$USER_DIFF_1H") GB/giờ"
        fi
        
        USER_REMAINING_GB=$(echo "$USER_QUOTA_GB - $GB_NOW" | bc -l)
        if (( $(echo "$USER_REMAINING_GB <= 0" | bc -l) )); then
            USER_PREDICTION_TEXT="Đã vượt quá hạn ngạch cho phép (Chạm Hard Limit)."
        else
            USER_HOURS_LEFT=$(echo "$USER_REMAINING_GB / $USER_DIFF_1H" | bc -l)
            USER_TIME_FORMATTED=$(convert_to_hours_mins "$USER_HOURS_LEFT")
            USER_PREDICTION_TEXT="Còn khoảng *${USER_TIME_FORMATTED}* nữa sẽ chạm giới hạn cứng (Hard Limit)."
        fi
    else
        if [ "$USER_PCT" -ge 100 ]; then
            USER_PREDICTION_TEXT="Đã vượt quá hạn ngạch cho phép (Chạm Hard Limit)."
        elif [ "$USER_PCT" -ge 75 ]; then
            USER_PREDICTION_TEXT="Sắp đầy bộ nhớ (Đã dùng > 75% hạn ngạch, dữ liệu đi ngang)."
        fi
    fi
    
    # --- LOGIC PHÁT HIỆN ĐỘT BIẾN THÔNG MINH (CHỐNG SÓT KHI KHÔNG RM -RF) ---
    USER_DIFF_20M=$(echo "$GB_NOW - $GB_20_MIN_AGO" | bc -l 2>/dev/null)
    USER_DIFF_20M=$(format_float "$USER_DIFF_20M")
    
    # Trường hợp 1: Thư mục trống/Chưa có lịch sử (lịch sử bằng 0) mà hiện tại > 0.5 GB.
    IS_NEW_SPIKE=$(awk -v now="$GB_NOW" -v old="$GB_20_MIN_AGO" 'BEGIN {if (now > 0.5 && old < 0.1) print "true"; else print "false"}')
    
    # Trường hợp 2: Có lịch sử, dung lượng đang cực kì lớn (> 1 GB) nhưng đứng im (do chạy test liên tục không rm -rf).
    IS_STUCK_LARGE_FILE=$(awk -v now="$GB_NOW" -v diff="$USER_DIFF_20M" 'BEGIN {if (now > 1.0 && diff <= 0) print "true"; else print "false"}')

    if [ "$IS_NEW_SPIKE" = "true" ]; then
        USER_DIFF_20M="$GB_NOW"
    elif [ "$IS_STUCK_LARGE_FILE" = "true" ]; then
        USER_DIFF_20M="$GB_NOW" 
    fi
    
    # Tính toán tốc độ ghi trung bình mỗi phút
    if (( $(echo "$USER_DIFF_20M > 0" | bc -l 2>/dev/null) )); then
        DIFF_MB=$(echo "$USER_DIFF_20M * 1024" | bc -l 2>/dev/null)
        SPEED_MB_PER_MIN=$(echo "scale=2; $DIFF_MB / 20" | bc -l 2>/dev/null)
        SPEED_MB_PER_MIN=$(format_float "$SPEED_MB_PER_MIN")
        
        # Nếu tốc độ vượt ngưỡng quy định (100MB/phút) hoặc bị kẹt dung lượng lớn chưa xử lý
        if (( $(echo "$SPEED_MB_PER_MIN >= $ANOMALY_THRESHOLD_MB_PER_MIN" | bc -l 2>/dev/null) )) || [ "$IS_STUCK_LARGE_FILE" = "true" ]; then
            ANY_ANOMALY_DETECTED=true
            ANOMALY_USER_LIST="${ANOMALY_USER_LIST}
👤 *User:* \`${USERNAME}\`
📈 *Dung lượng tăng:* \`+${USER_DIFF_20M} GB\`
🚀 *Tốc độ ghi trung bình:* \`${SPEED_MB_PER_MIN} MB/phút\` (Tăng đột biến!)
--------------------------------------"
            echo "[$CURRENT_DATE_TIME] [WARNING] Bất thường từ user ${USERNAME}: ${SPEED_MB_PER_MIN} MB/phút" >> "$LOG_FILE"
        fi
    fi
    
    update_history_file "$USER_HIST_FILE" "$GB_NOW"
    
    USER_ROW=$(printf "\n%-14s %-10s %-10s" "$USERNAME" "${GB_NOW}G" "${USER_QUOTA_GB}G")
    DASHBOARD_TEXT="${DASHBOARD_TEXT}${USER_ROW}"
    
    # Gom danh sách user vượt ngưỡng 75%
    if [ "$USER_PCT" -ge "$USER_ALERT_THRESHOLD_PCT" ]; then
        ANY_USER_EXCEEDED=true
        USER_REPORTS="${USER_REPORTS}
👤 *User:* \`${USERNAME}\` (🚨 *VƯỢT NGƯỠNG 75%*)
💾 *Đã dùng:* \`${GB_NOW} GB\` / \`${USER_QUOTA_GB}.0 GB\` (${USER_PCT}%)
📈 *Tốc độ ghi trung bình (1h qua):* \`${USER_SPEED_TEXT}\`
⏱️ *Dự đoán cạn kiệt:* ${USER_PREDICTION_TEXT}
"
    fi
done < <(awk -F: '$3 >= 1000 && $1 != "nobody" {print $1}' /etc/passwd)

DASHBOARD_TEXT="${DASHBOARD_TEXT}
\`\`\`"

# --- PHẦN III: GIÁM SÁT Ổ ĐĨA HỆ THỐNG ---
DISK_TOTAL_GB=$(df -P -BG / | awk 'NR==2 {print $2}' | grep -oE '[0-9]+')
DISK_USED_GB=$(df -P -BG / | awk 'NR==2 {print $3}' | grep -oE '[0-9]+')
DISK_USE_PCT=$(df -P / | awk 'NR==2 {print $5}' | grep -oE '[0-9]+')

SYS_NOW="$DISK_USED_GB"
SYS_60_MIN_AGO=$(read_history "$SYS_HISTORY_FILE" 12)

SYS_DIFF_1H=$(echo "$SYS_NOW - $SYS_60_MIN_AGO" | bc -l)
SYS_DIFF_1H=$(format_float "$SYS_DIFF_1H")

SYS_SPEED_TEXT="0 MB/giờ"
SYS_PREDICTION_TEXT="Còn hơn 30 ngày nữa (Dữ liệu ổn định)."

if (( $(echo "$SYS_DIFF_1H > 0" | bc -l) )); then
    if (( $(echo "$SYS_DIFF_1H < 1" | bc -l) )); then
        # Sử dụng awk làm tròn thay cho printf để tránh lỗi Locale
        SYS_SPEED_MB=$(awk -v diff="$SYS_DIFF_1H" 'BEGIN {print int(diff * 1024 + 0.5)}')
        SYS_SPEED_TEXT="${SYS_SPEED_MB} MB/giờ"
    else
        SYS_SPEED_TEXT="$(printf "%.2f" "$SYS_DIFF_1H") GB/giờ"
    fi
    
    LIMIT_GB=$(echo "scale=2; $DISK_TOTAL_GB * $DISK_LIMIT_PCT / 100" | bc -l)
    REMAINING_GB=$(echo "$LIMIT_GB - $SYS_NOW" | bc -l)
    
    if (( $(echo "$REMAINING_GB <= 0" | bc -l) )); then
        SYS_PREDICTION_TEXT="Đã vượt quá ngưỡng giới hạn vật lý quy định (${DISK_LIMIT_PCT}%)."
    else
        SYS_HOURS_LEFT=$(echo "$REMAINING_GB / $SYS_DIFF_1H" | bc -l)
        SYS_TIME_FORMATTED=$(convert_to_hours_mins "$SYS_HOURS_LEFT")
        SYS_PREDICTION_TEXT="Còn khoảng *${SYS_TIME_FORMATTED}* nữa sẽ đầy ổ đĩa (Chạm ngưỡng cảnh báo ${DISK_LIMIT_PCT}%)."
    fi
fi

update_history_file "$SYS_HISTORY_FILE" "$SYS_NOW"

# --- PHẦN IV: KHỞI TẠO NỘI DUNG THÔNG BÁO HỆ THỐNG ---
SYSTEM_REPORT="
⚙️ *HỆ THỐNG GIÁM SÁT Ổ ĐĨA HỆ THỐNG (SYSTEM)*
💾 *Ổ đĩa đã dùng:* \`${DISK_USED_GB} GB\` / \`${DISK_TOTAL_GB}.0 GB\` (${DISK_USE_PCT}%)
📈 *Tốc độ ghi hệ thống (1h qua):* \`${SYS_SPEED_TEXT}\`
⏱️ *Dự đoán cạn kiệt:* ${SYS_PREDICTION_TEXT}"

HEX_NEWLINE=$'\n'
FOOTER="${HEX_NEWLINE}(Lần quét cuối: ${CURRENT_TIME} - Chu kỳ quét: 5 phút/lần)"

# --- PHẦN V: LOGIC GỬI THÔNG BÁO TỔNG HỢP (TÁCH BIỆT RÕ RÀNG UI/UX) ---
ANOMALY_SECTION=""
if [ "$ANY_ANOMALY_DETECTED" = "true" ]; then
    ANOMALY_SECTION="

🚨 *PHÁT HIỆN TỐC ĐỘ GHI BẤT THƯỜNG (Có thể là Ransomware/Loop Log)*
⚠️ *Vui lòng kiểm tra khẩn cấp tiến trình của các user bên dưới!*
${ANOMALY_USER_LIST}
======================================"
fi

USER_REPORTS_SECTION=""
if [ "$ANY_USER_EXCEEDED" = "true" ]; then
    USER_REPORTS_SECTION="

🚨 *DANH SÁCH USER VƯỢT NGƯỠNG DUNG LƯỢNG (>=75%)*
${USER_REPORTS}
======================================"
fi

if [ "$ANY_ANOMALY_DETECTED" = "true" ] || [ "$ANY_USER_EXCEEDED" = "true" ] || [ "$DISK_USE_PCT" -ge "$SYS_ALERT_THRESHOLD_PCT" ]; then
    MASTER_TELEGRAM_MSG="${DASHBOARD_TEXT}${ANOMALY_SECTION}${USER_REPORTS_SECTION}${SYSTEM_REPORT}${FOOTER}"
    send_telegram "$MASTER_TELEGRAM_MSG"
fi

# --- PHẦN VI: KỊCH BẢN KHẨN CẤP & AUTO-HEALING (SIÊU AN TOÀN) ---
get_top_large_files() {
    echo "🔍 *DANH SÁCH FILE CHIẾM NHIỀU DUNG LƯỢNG NHẤT:*
\`\`\`
$(printf "%-8s %-10s %-12s\n" "Size" "Owner" "File Path")
--------------------------------------------"
    find / -type f -not -path "/proc/*" -not -path "/sys/*" -not -path "/dev/*" -not -path "/run/*" -exec du -sh {} + 2>/dev/null | \
    sort -rh | head -n 5 | while read -r size filepath; do
        owner=$(stat -c '%U' "$filepath" 2>/dev/null)
        [ -z "$owner" ] && owner="unknown"
        short_path="$filepath"
        if [ ${#short_path} -gt 25 ]; then
            short_path="...${short_path: -22}"
        fi
        printf "%-8s %-10s %-12s\n" "$size" "$owner" "$short_path"
    done
    echo "\`\`\`"
}

# HÀM LIỆT KÊ THƯ MỤC CHỨA NHIỀU FILE NHẤT (QUÉT INODE TỐI ƯU TỐC ĐỘ CAO)
get_top_inode_directories() {
    echo "📁 *TOP THƯ MỤC CHỨA NHIỀU TẬP TIN NHẤT (CHIẾM INODE):*
\`\`\`
$(printf "%-8s %-25s\n" "Files" "Directory Path")
--------------------------------------------"
    # Chỉ định vị trí trọng điểm sinh rác và ép maxdepth 2 để chạy nhanh tức thì
    find /tmp /var/log /var/tmp -maxdepth 2 -type d 2>/dev/null | while read -r dir; do
        file_count=$(find "$dir" -maxdepth 1 -type f 2>/dev/null | wc -l)
        if [ "$file_count" -gt 50 ]; then 
            echo "$file_count $dir"
        fi
    done | sort -rh | head -n 5 | while read -r count dirpath; do
        short_dir="$dirpath"
        if [ ${#short_dir} -gt 25 ]; then
            short_dir="...${short_dir: -22}"
        fi
        printf "%-8s %-25s\n" "$count" "$short_dir"
    done
    echo "\`\`\`"
}

if [ "$DISK_USE_PCT" -ge "$DISK_LIMIT_PCT" ]; then
    LARGE_FILES_LIST=$(get_top_large_files)
    
    CRITICAL_ALERT="🚨 *[CRITICAL] Ổ ĐĨA VƯỢT NGƯỠNG NGUY CẤP DISK LIMIT (${DISK_LIMIT_PCT}%)!*
${SYSTEM_REPORT}

${LARGE_FILES_LIST}
🛠️ *Hệ thống đang tiến hành kích hoạt Auto-Healing dọn dẹp an toàn...*"
    send_telegram "$CRITICAL_ALERT"
    
    echo "[$CURRENT_DATE_TIME] [CRITICAL] Vượt ngưỡng Disk Limit! Chạy Auto-Healing an toàn..." >> "$LOG_FILE"
    
    find /var/log -name "*.gz" -mtime +3 -delete 2>/dev/null
    
    DELETED_COUNT=0
    SKIPPED_COUNT=0
    
    while read -r temp_file; do
        if [ -f "$temp_file" ]; then
            if lsof "$temp_file" >/dev/null 2>&1; then
                echo "[$CURRENT_DATE_TIME] [SAFE-HEALING] Bỏ qua file $temp_file vì có tiến trình đang sử dụng." >> "$LOG_FILE"
                ((SKIPPED_COUNT++))
            else
                rm -f "$temp_file"
                echo "[$CURRENT_DATE_TIME] [SAFE-HEALING] Đã xóa thành công file rác: $temp_file" >> "$LOG_FILE"
                ((DELETED_COUNT++))
            fi
        fi
    done < <(find /tmp -type f \( -name "*.tmp" -o -name "*.log" -o -name "fake_*" -o -name "*.img" \) -mmin +1 2>/dev/null)
    
    NEW_USE_PCT=$(df -P / | awk 'NR==2 {print $5}' | grep -oE '[0-9]+')
    echo "[$CURRENT_DATE_TIME] [INFO] Auto-Healing hoàn tất. Xóa: $DELETED_COUNT, Giữ lại bảo vệ: $SKIPPED_COUNT. Dung lượng mới: ${NEW_USE_PCT}%" >> "$LOG_FILE"
    
    HEALED_REPORT="✅ *[AUTO-HEALING COMPLETED]*
• Kết quả tự phục hồi dung lượng (Chế độ An Toàn):
• Ban đầu: \`${DISK_USE_PCT}%\` -> Hiện tại: \`${NEW_USE_PCT}%\`
• Số tệp rác cũ đã giải phóng: \`${DELETED_COUNT}\` tệp.
• Số tệp bận được bảo bệ an toàn: \`${SKIPPED_COUNT}\` tệp."
    send_telegram "$HEALED_REPORT"
fi

# --- PHẦN VII: KIỂM TRA INODE HỆ THỐNG ---
INODE_USE_PCT=$(df -i / | awk 'NR==2 {print $5}' | sed 's/%//')
if [ "$INODE_USE_PCT" -ge "$INODE_LIMIT_PCT" ]; then
    TOP_INODE_DIRS=$(get_top_inode_directories)

    INODE_DELETED=0
    while read -r empty_file; do
        if [ -f "$empty_file" ]; then
            if ! lsof "$empty_file" >/dev/null 2>&1; then
                rm -f "$empty_file"
                ((INODE_DELETED++))
            fi
        fi
    done < <(find /tmp -type f -size 0 -mmin +1 2>/dev/null)
    
    INODE_ALERT="🚨 *[CRITICAL] INODE HỆ THỐNG NGUY CẤP!* (\`${INODE_USE_PCT}%\`)
${TOP_INODE_DIRS}
🛠️ *Kết quả Auto-Healing:* Đã giải phóng an toàn \`${INODE_DELETED}\` file rác rỗng (0-byte, không hoạt động)."
    send_telegram "$INODE_ALERT"
fi
