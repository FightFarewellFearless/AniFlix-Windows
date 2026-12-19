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
