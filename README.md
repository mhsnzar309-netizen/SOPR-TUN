# SOPR TUN 0.9.4

[Source and instructions](https://github.com/mhsnzar309-netizen/SOPR-TUN/tree/660f551b555c31f3440380f0aac3e7280719b4ed) · [SHA256SUMS](SHA256SUMS) · [Licenses](THIRD_PARTY_NOTICES.md)

روی Ubuntu یا Debian برای نصب حالت کم‌مصرف همراه پنل ۲.۸.۱ از دستور زیر استفاده کنید.

```bash
f=$(mktemp) && curl -fL --connect-timeout 15 --max-time 60 https://raw.githubusercontent.com/mhsnzar309-netizen/SOPR-TUN/sopr-0.9.4/install.sh -o "$f" && sudo bash "$f" --low-memory --with-xui --no-menu
```

فایل‌های اجرایی این شاخه برای Linux روی amd64 و arm64 ساخته شده‌اند. با حذف `--with-xui` فقط SOPR TUN و داشبورد آن نصب می‌شوند.
