#!/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
DISK_LIMIT=80
INODE_LIMIT=85
LOG_FILE="/var/log/custom_monitor/alert.log"
TELEGRAM_TOKEN="8621085698:AAHH6Cyg6FthJlC1FnvP9s34EPhwp3AvUSQ"
CHAT_ID="5390101165"

TIMESTAMP=$(date "+%Y-%m-%d %H:%M:%S")
CURRENT_DISK=$(df -h / | awk 'NR==2 {print $5}' | sed 's/%//')
CURRENT_INODE=$(df -i / | awk 'NR==2 {print $5}' | sed 's/%//')

# KIỂM TRA Ổ ĐĨA
if [ "$CURRENT_DISK" -gt "$DISK_LIMIT" ]; then
    echo "[$TIMESTAMP] [CRITICAL] O dia vuot nguong: ${CURRENT_DISK}%!" >> $LOG_FILE
    TOP_FILES=$(find / -xdev -type f -exec ls -lh {} + 2>/dev/null | sort -rh -k5 | head -n 5)
    BIGGEST_FILE=$(echo "$TOP_FILES" | head -n 1 | awk '{print $5, $9}')
    
    TEXT_DISK="⚠️ [MÁY CHỦ KALI] CẢNH BÁO DUNG LƯỢNG!%0A❌ Ổ đĩa đã đầy: ${CURRENT_DISK}% (Ngưỡng: ${DISK_LIMIT}%)%0A🔥 File rác chiếm chỗ:%0A👉 ${BIGGEST_FILE}"
    curl -s -X POST "https://api.telegram.org/bot${TELEGRAM_TOKEN}/sendMessage" -d "chat_id=${CHAT_ID}&text=${TEXT_DISK}" > /dev/null
fi

# KIỂM TRA INODE
if [ "$CURRENT_INODE" -gt "$INODE_LIMIT" ]; then
    echo "[$TIMESTAMP] [CRITICAL] Chi so Inode can kiet: ${CURRENT_INODE}%!" >> $LOG_FILE
    TOP_INODES=$(find / -xdev -printf '%h\n' 2>/dev/null | sort | uniq -c | sort -k 1 -n -r | head -n 3)
    WORST_DIR=$(echo "$TOP_INODES" | head -n 1 | sed -e 's/^[ \t]*//')
    
    TEXT_INODE="⚠️ [MÁY CHỦ KALI] CẢNH BÁO INODE!%0A❌ Inode cạn kiệt: ${CURRENT_INODE}% (Ngưỡng: ${INODE_LIMIT}%)%0A🔥 Thư mục chứa nhiều file nhất:%0A👉 Số lượng | Thư mục: ${WORST_DIR}"
    curl -s -X POST "https://api.telegram.org/bot${TELEGRAM_TOKEN}/sendMessage" -d "chat_id=${CHAT_ID}&text=${TEXT_INODE}" > /dev/null
fi
