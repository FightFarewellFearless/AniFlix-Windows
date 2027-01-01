# v0.2.4 - (01-Januari-2027)
## Diperbaiki
- [Softkomik] Error gagal dekripsi payload
# v0.2.3 - (30-Desember-2026)
## Diperbaiki
- Softkomik dan Komikindo Error
# v0.2.2 - (29-Desember-2026)
## Diperbaiki
- [Komiku] Memperbaiki data komik
# v0.2.1 - (26-Desember-2026)
## Diperbaiki
- Memperbaiki banyak sekali masalah dan bug pada fitur sinkronisasi data antar perangkat
# v0.2.0 - (25-Desember-2026)
## ✨ Yang Baru
- **Sinkronisasi Perangkat (Cross-Device Sync)**: Kini bisa menyinkronkan data secara terenkripsi *end-to-end* antar perangkat AniFlix (Windows & Android) menggunakan kode pairing.
  - Dilengkapi bagian **Sinkronisasi Perangkat** di menu **Pengaturan** dengan pilihan cakupan data (riwayat tonton & baca, tonton nanti, riwayat pencarian, dan pengaturan umum) serta dialog pemilihan penggabungan data awal saat kedua perangkat sudah memiliki data.
  - Tombol sinkronisasi cepat lengkap dengan indikator status ditambahkan di tab **Saya**, disertai sinkronisasi otomatis saat aplikasi dibuka dan ketika ada perubahan riwayat, tonton nanti, pencarian, atau pengaturan.
## ⚡ Peningkatan
- **Lebih Hemat Penulisan SSD saat Sinkronisasi**: Pengecekan sinkronisasi ketika data sudah terbaru (*no-op*) tidak lagi menulis ulang metadata ke disk, menghindari penulisan SSD yang tidak perlu.
- **[Film] Dukungan `progressToken` & Pembaruan Token Streaming**: Memperbarui `FilmScraper` dan `HlsProxyServer` dengan dukungan `progressToken`, validasi URL redeem, serta manajemen pembaruan klaim dan rotasi token yang lebih andal agar pemutaran dan unduhan film tidak terputus akibat token kedaluwarsa.
# v0.1.5 (24-Desember-2026)
## Diperbaiki
- [Film] Pemilihan resolusi yang hanya punya 1 pilihan yaitu 'Auto' atau terdapat 3 'Auto'
# v0.1.4 - (23-Desember-2026)
## ✨ Yang Baru
- **Normalisasi Audio Film & Volume Boost hingga 200%**: Pemutar video kini dilengkapi pengaturan audio (`Pengaturan Audio` lewat menu Pengaturan atau pintasan `A`) dengan tiga mode (**Normal**, **Normalisasi Film** memakai `dynaudnorm` + downmix stereo untuk memperjelas dialog film tanpa membuat efek keras pecah, dan **Mode Malam** dengan kompresi lebih kuat serta limiter), plus boost volume perangkat lunak hingga 200% lengkap dengan preset cepat (`100%`, `150%`, `200%`) dan tombol reset. Mode **Normalisasi Film** aktif otomatis sebagai bawaan pada pemutar film.
## ⚡ Peningkatan
- **Tata Letak Control Bar Pemutar Lebih Rapi**:
  - Slider volume diperbaiki proporsinya agar sejajar dengan seek bar, dipindahkan ke sisi kiri bersama kontrol pemutaran, dan persentase volume hanya tampil saat boost (`> 100%`).
  - Kontrol pengaturan sekunder (**Audio & Boost**, **Kecepatan Putar**, **Upscaling Video**, dan **Mode Skala**) diringkas ke satu tombol menu **Pengaturan** di sisi kanan lengkap dengan titik indikator status aktif.
  - Status audio aktif kini juga ditampilkan di overlay info pemutar (`I`) dan kartu informasi stream film.
## 🛠️ Diperbaiki
- Menyelaraskan daftar **Pintasan Pemutar Video** agar cocok 1:1 dengan seluruh pintasan keyboard dan mouse yang aktif di pemutar (`S`, `A`, `C`, `U`, `P`, `Esc`, `Klik`, serta batas volume `↑ / ↓` hingga 200%).
# v0.1.3 - (22-Desember-2026)
## ✨ Yang Baru
- **Antrean & Persistensi Unduhan**: Daftar unduhan kini tersimpan otomatis di database lokal (tidak hilang saat aplikasi ditutup; tugas aktif/antrean dipulihkan sebagai dijeda) lengkap dengan batas unduhan bersamaan (default 3, dapat diatur 1–5 tugas) serta pengaturan folder unduhan default langsung di menu Pengaturan.
- **Unduh Batch Episode & Chapter CBZ**: Kini bisa memilih banyak episode anime (*direct stream*) atau banyak chapter komik sekaligus untuk dimasukkan ke antrean unduhan dan dikemas menjadi file `.cbz`.
- **Mode Baca Komik Online (Vertikal, LTR, & RTL)**: Pembaca komik online kini mendukung pilihan mode **Vertikal (Webtoon)**, **Halaman (Kiri → Kanan)**, dan **Manga (Kanan → Kiri)** lengkap dengan zoom (`InteractiveViewer`), navigasi panah keyboard, dan preferensi mode yang tersimpan otomatis.
- **Fitur Pemutar Desktop Baru**:
  - **Skip Intro (+85 detik)** lewat tombol `+85d` atau pintasan keyboard `S`.
  - **Mini-Player / Always-on-Top** lewat tombol PiP atau pintasan keyboard `P` yang mengecilkan jendela pemutar tetap di atas jendela lain dan memulihkan ukuran sebelumnya saat keluar.
- **Integrasi Windows SMTC & Mode Audio**: Opsi **Info Media Sedang Diputar** kini terhubung ke Windows System Media Transport Controls (kontrol Play/Pause/Stop/Next/Previous di taskbar & tombol media keyboard), dan **Mode Pencampuran Audio** (`Mute Lain`) kini menerapkan mode eksklusif WASAPI di pemutar video.
- **Single-Instance & Asosiasi File `.cbz`**: Membuka AniFlix atau klik ganda file `.cbz` saat aplikasi sudah berjalan akan memfokuskan jendela yang ada dan langsung membuka file `.cbz` tersebut. Installer Windows juga kini menyertakan opsi asosiasi file `.cbz`.
## ⚡ Peningkatan
- **Performa Halaman Beranda Lebih Ringan**: Widget jam & baterai di Beranda dipisahkan agar tidak me-rebuild seluruh halaman tiap detik, dan pengecekan level baterai dibatasi menjadi setiap 60 detik.
## 🛠️ Diperbaiki
- Menghapus tombol kosong tersembunyi di layar startup (`ConnectScreen`) yang sebelumnya masih memakan area klik/fokus.
# v0.1.2 - (19-Desember-2026)
## ✨ Yang Baru
- **Backup & Restore Kompatibel dengan AniFlix Android**: File `.aniflix.txt` dari versi Android kini bisa dipulihkan di Windows (dan sebaliknya). Restore menggabungkan riwayat, daftar tonton nanti, dan riwayat pencarian berdasarkan data terbaru tanpa menimpa data yang sudah ada.
- **Mode Mixing Audio** kini mengikuti pilihan versi Android: Otomatis, Mute Lain, Campur, dan Kecilkan Lain.
## ⚡ Peningkatan
- **Lebih Hemat Penulisan SSD**:
  - Riwayat tontonan/bacaan tidak lagi ditulis ulang seluruhnya setiap kali progres disimpan, hanya item yang berubah.
  - Progres video disimpan setiap ±30 detik saat memutar, serta saat jeda, geser durasi, atau keluar dari pemutar. Tidak ada penulisan saat video dijeda.
  - Progres baca komik dan novel hanya disimpan ketika halaman atau persentase benar-benar berubah.
  - Database lokal memakai mode WAL yang lebih ringan untuk SSD, dan pengaturan subtitle tidak lagi disimpan di setiap geseran slider.
  - Cache disk WebView2 dibatasi, dan WebView latar belakang untuk film otomatis dimatikan setelah 2 menit tidak dipakai.
  - File `.cbz` dibaca langsung dari memori tanpa mengekstrak gambar ke folder sementara.
## 🛠️ Diperbaiki
- Posisi halaman komik dan persentase novel dari backup tidak lagi salah terbaca di AniFlix Android.
- Riwayat ganda yang muncul setelah restore backup antar platform.
- Pilihan mode audio dari backup Android tidak lagi menyebabkan dropdown pengaturan error.
# v0.1.1 - (19-Desember-2026)
## Diperbaiki
- Display version
# v0.1.0 - (19-Desember-2026)
Selamat datang di rilis perdana **AniFlix untuk Windows**! Versi ini dibangun khusus untuk pengalaman desktop Windows (64-bit) yang cepat, nyaman, dan lengkap.
## ✨ Yang Baru & Fitur Utama
- **Nonton Anime, Movie & Film**: Jelajahi, cari, lihat detail lengkap, dan tonton langsung dari satu aplikasi.
- **Baca Komik, Novel & File CBZ**: Nikmati koleksi Manga, Manhwa, Manhua dari berbagai sumber, baca novel dengan nyaman, serta buka arsip komik `.cbz` langsung dari komputermu.
- **Pemutar Video Nyaman**:
  - Pemutaran lancar dengan dukungan mode layar penuh (*fullscreen*) yang pas untuk desktop.
  - Pengaturan tampilan subtitle sesuai selera (ukuran, posisi, dan gaya).
  - Tampilan info pemutaran dan status kualitas video langsung di layar.
- **Peningkat Kualitas Video (Upscaling)**:
  - **Anime4K** siap pakai dengan pilihan mode *Fast* maupun *HQ* agar gambar anime lebih tajam, halus, atau lebih bersih.
  - **NVIDIA RTX Video Super Resolution (VSR)** untuk pengguna kartu grafis RTX dengan pilihan skala otomatis, 1.5x, atau 2.0x.
  - Deteksi GPU otomatis dan opsi beralih ke GPU performa tinggi langsung dari menu pengaturan.
- **Download untuk Nonton Offline**: Unduh episode favoritmu dan pantau progresnya melalui Download Manager di dalam aplikasi.
- **Riwayat & Tonton Nanti**: Semua riwayat tontonan, bacaan, dan daftar simpanan tersimpan rapi secara lokal di perangkatmu.
- **Fitur Pelengkap**:
  - **Cari dengan Gambar**: Temukan anime cukup dengan mengunggah potongan gambar/screenshot.
  - **Buka dari Link**: Langsung buka konten tertentu dengan menempelkan tautannya.
  - **Terjemahan & Pergantian Domain Otomatis**: Membantu menjaga kenyamanan akses konten.
  - Pengumuman terbaru, tips penggunaan, halaman **Tentang**, dan **Changelog** di dalam aplikasi.
- **Akses Lebih Stabil**: Dukungan bawaan untuk menangani halaman yang dilindungi verifikasi Cloudflare secara otomatis.
## 🔄 Update & Instalasi
- **Update Otomatis di Dalam Aplikasi**: AniFlix akan memberi tahu saat versi baru tersedia, menampilkan daftar perubahannya, mengunduh secara otomatis (memilih installer `.exe` atau versi portabel `.zip` sesuai instalasimu), lalu memverifikasi keamanan file sebelum dipasang.
- **Dua Pilihan Unduhan**: Tersedia versi **Installer (`.exe`)** untuk instalasi praktis dan versi **Portabel (`.zip`)** yang bisa langsung dijalankan tanpa instalasi.
## 📝 Catatan
- Aplikasi masih dalam tahap **Beta**. Jika menemukan kendala atau bug, silakan laporkan melalui halaman GitHub Issues atau Discord kami.
- Membutuhkan **Windows 10 (64-bit) versi 1809** atau lebih baru dan **Microsoft Edge WebView2 Runtime**.
