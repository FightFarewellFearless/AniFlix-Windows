# AniFlix untuk Windows

<p align="center">
  <img src="./assets/app_icon.png" width="160" alt="Ikon AniFlix">
</p>

<p align="center">
  Aplikasi desktop untuk menonton anime dan film, membaca komik dan novel, serta membuka arsip komik CBZ.
  <br>
  Dibangun dengan Flutter untuk Windows.
</p>

---

## Fitur

| Fitur | Keterangan |
| :--- | :--- |
| Anime, film, dan serial | Telusuri judul dan putar video melalui pemutar desktop. |
| Komik dan novel | Baca komik serta novel dari sumber yang tersedia di aplikasi. |
| Pembaca CBZ | Buka arsip CBZ dari komputer, termasuk dengan memilih berkas melalui dialog file. |
| Unduhan video | Kelola unduhan dari aplikasi dan tentukan folder penyimpanan. |
| Riwayat dan daftar tonton nanti | Simpan riwayat tontonan atau bacaan dan judul yang ingin dibuka kembali. |
| Pengaturan pemutar | Atur subtitle dan opsi pemutar yang tersedia di perangkat. |
| Data lokal | Cadangkan dan pulihkan pengaturan serta data aplikasi. |

## Persyaratan

- Windows 10 versi 1809 atau lebih baru.
- Flutter SDK dengan Dart SDK versi 3.12.2 hingga sebelum 4.0.0, sesuai batas di `pubspec.yaml`.
- Visual Studio dengan workload **Desktop development with C++** dan Windows SDK.
- Microsoft Edge WebView2 Runtime.

## Menjalankan dari source

Pastikan Flutter dan perangkat Windows terdeteksi dengan `flutter doctor`, lalu jalankan perintah berikut dari folder proyek:

```powershell
flutter pub get
flutter run -d windows
```

Untuk membuat build release:

```powershell
flutter build windows --release
```

Folder hasil build berada di:

```text
build\windows\x64\runner\Release\
```

Jalankan `aniflix.exe` dari folder tersebut. Sertakan seluruh isi folder saat memindahkan aplikasi ke komputer lain, bukan hanya berkas `.exe`.

## Catatan sumber konten

AniFlix mengakses sumber pihak ketiga. Ketersediaan konten dan fungsi terkait dapat berubah jika penyedia mengubah layanan atau situsnya. AniFlix tidak berafiliasi dengan pemilik konten yang ditampilkan. Gunakan layanan resmi berlisensi jika tersedia dan pastikan penggunaan aplikasi mematuhi aturan yang berlaku di wilayah Anda.

## Proyek AniFlix

Lihat [repositori utama dan komunitas AniFlix](https://github.com/FightFarewellFearless/AniFlix).
