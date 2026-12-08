# KoDes_Retail_Documentation

# KoDes Retail: Dokumentasi Proyek Database Relasional

> Dari data mentah ke database 3NF: langkah pemrosesan, struktur tabel, dan seluruh query beserta outputnya.
> 

# 1. Ringkasan

**Tujuan dan cakupan.** Dokumen ini menggabungkan temuan kualitas data, langkah pemrosesan, model relasional final, dan seluruh query beserta outputnya. Rujukan desain adalah ERD dan `sql/schema.sql` saat ini, yang memuat atribut operasional tambahan (kontak customer, level stok, status dan metode pembayaran invoice, kategori dan harga katalog produk). Delapan kolom sumber hanyalah `Invoice`, `StockCode`, `Description`, `Quantity`, `InvoiceDate`, `Price`, `Customer ID`, dan `Country`; kolom lain mendukung kebutuhan database dan pelaporan tugas, dan sebagian bersifat turunan atau sintetis (ditandai di bagian 3.10).

| Item | Nilai |
| --- | --- |
| Sumber data | 1 file CSV flat, 8 kolom (`Invoice`, `StockCode`, `Description`, `Quantity`, `InvoiceDate`, `Price`, `Customer ID`, `Country`), **1,067,371 baris**, 01/12/2009 – 09/12/2011 |
| Hasil akhir | `invoice_line` **1,022,975 baris**, `invoice` 47,915, `product` 4,755 (sudah memuat atribut stok), `customer` 5,877 (5,876 terdaftar + 1 Guest) |
| Penghapusan | **44,396 baris (4.16%)** dari batas 10% (106,737 baris); sisa 5.84% |
| DBMS | PostgreSQL (Supabase) dan salinan SQLite lokal |
| Cleaning | Satu pipeline Python yang bisa diulang (`imputer.py`), seluruh data diproses tanpa sampling |

| Phase | Deliverable | File |
| --- | --- | --- |
| 1. Analisis & desain | ERD 3NF + dokumentasi | `docs/erd.png`, dokumen ini |
| 2. Implementasi | DDL + import seluruh data | `sql/schema.sql`, `data/processed/*.csv` |
| 3. Queries | 5 skenario DML | `sql/queries.sql` |
| 4. Advanced | Trigger stok + `GetCustomerInvoiceHistory` | `sql/advanced.sql` |

---

# 2. Langkah pemrosesan data, dari mentah sampai selesai

## 2.1 Gambaran alur

| Langkah | Proses | Hasil |
| --- | --- | --- |
| Awal | Data mentah (ekspor lengkap) | 1,067,371 baris; 53,628 invoice; 5,131 StockCode; 5,942 customer ber-ID |
| 3 | Hapus duplikat identik | −34,335 → **1,033,036** baris |
| 4a | Hapus StockCode administratif | −5,823 baris (sebelum digabung) |
| 4b | Hapus Description kosong total | −4,275 baris (sebelum digabung) |
| 4 | Gabungan 4a dan 4b (union); 37 baris masuk dua aturan sekaligus | −10,061 → **1,022,975** baris |
| 5 | Koreksi nilai (harga, nama, status, tanggal, quantity) | 1,022,975 baris (tidak ada yang dihapus) |
| 6 | Akun Guest untuk seluruh transaksi anonim (15 negara) | 4,036 invoice / 228,752 baris |
| 7 | Pecah menjadi 4 tabel + kolom sintetis | customer 5,877 · product 4,755 · invoice 47,915 · invoice_line 1,022,975 |
| 8 | Audit kualitas | Lolos 100% |
| 9 | Bangun database, backup, sinkron Supabase | 0 pelanggaran foreign key |

## 2.2 Langkah 1: kenali data mentah

Sebelum mengubah apa pun, data diprofil per kolom. Temuan utama (dihitung pada 1,033,036 baris setelah duplikat dihapus):

| Kolom | Temuan | Jumlah | Penanganan |
| --- | --- | --- | --- |
| Invoice | Prefix `C` (pembatalan/retur) | 19,104 baris | Status `Cancelled`; quantity disimpan positif |
| Invoice | Satu invoice punya lebih dari satu timestamp (selisih detik–menit) | 83 invoice | `invoice_date` = timestamp paling awal |
| StockCode | Kode bukan barang (ongkir, biaya bank, adjustment, voucher, data uji) | 5,823 baris | Dihapus (langkah 4); kode dicocokkan persis |
| StockCode | `(Invoice, StockCode)` kembar, sehingga tidak unik | 11,162 pasangan | `invoice_line` tanpa PK, sesuai arahan dosen |
| Description | Kosong total (selalu juga Price 0 dan tanpa customer) | 4,275 baris | Dihapus |
| Description | Satu StockCode punya lebih dari satu ejaan nama | 1,214 StockCode | Dirapikan (trim, huruf besar) lalu satu nama katalog modus per SKU |
| Description | Catatan staf di kolom nama (`damages`, `missing`, `found`, …) | ratusan variasi | Baris Price 0 atau qty negatif jadi `Loss`; nama katalog tidak diambil dari catatan |
| Quantity | Negatif tanpa prefix `C` (write-off, bukan retur) | 3,393 baris | Status `Loss`; quantity disimpan positif |
| Price | Price = 0 | 6,014 baris | Diimputasi (barang asli) atau `Loss` (catatan staf) |
| Customer ID | Kosong (transaksi anonim) | 235,151 baris (22.8%) | Semua dimasukkan ke akun Guest `0` |
| Customer ID | Tersimpan sebagai float (`13085.0`) | semua customer | Diubah menjadi teks tanpa `.0` |
| Country | Satu customer tercatat di lebih dari satu negara | 13 customer | `customer.country` = negara modus; `invoice.country` tetap negara transaksi |

Catatan: angka profiling di sini dihitung ulang pada data lengkap yang sudah dedup. Beberapa angka dari profiling awal pada file yang lebih lama (misalnya 19.260 baris prefix `C`, 5.980 baris kode administratif, 87.752 baris `(Invoice, StockCode)` kembar) berasal dari file yang kepotong atau belum di-dedup, dan daftar kode administratif lamanya masih memuat `DCGS*`.

## 2.3 Langkah 2: pastikan datanya lengkap

File ekspor pertama berisi 1.048.575 baris. Angka itu persis batas worksheet Excel (1.048.576 termasuk header), dan tanggalnya berhenti di 04/12/2011: **file itu terpotong**. Ekspor lengkap berisi **1,067,371 baris sampai 09/12/2011**, dan itu yang dipakai sebagai sumber resmi.

## 2.4 Langkah 3: hapus duplikat identik

Baris yang kedelapan kolomnya sama persis hanya muncul sekali.

|  | Baris |
| --- | --- |
| Sebelum | 1,067,371 |
| Duplikat dihapus | 34,335 (3.22%) |
| Sesudah | 1,033,036 |

Hasilnya disimpan sebagai `online_retail_data_dedup.csv`. `imputer.py` juga punya langkah dedup sendiri; pada file ini ia tidak menemukan duplikat tambahan.

## 2.5 Langkah 4: hapus baris yang bukan transaksi barang

| Aturan | Baris | Alasan |
| --- | --- | --- |
| StockCode administratif: `POST`, `DOT`, `M`, `D`, `S`, `ADJUST`, `ADJUST2`, `AMAZONFEE`, `BANK CHARGES`, `B`, `C2`, `C3`, `CRUK`, `GIFT`, `PADS`, `SP1002`, `TEST`, `TEST001`, `TEST002`, `GIFT_0001_*` | 5,823 | Bukan barang jualan; akan mencemari tabel `product`. Dicocokkan persis, bukan ‘mengandung teks’, supaya kode seperti `46000M` aman |
| Description kosong total | 4,275 | Tidak ada nama, harga, maupun pembeli yang bisa diselamatkan |
| **Gabungan (union)** | **10,061** | 37 baris cocok dengan lebih dari satu aturan, jadi tidak dihitung dua kali |

Dua keputusan penting:

- **Seluruh baris anonim dipertahankan** (228,752 baris di database akhir, dari 15 negara). Jumlahnya terlalu besar untuk dibuang tanpa merusak laporan per negara, dan itu guest checkout yang sah. Versi awal sempat menghapus anonim non-UK (2,892 baris yang hanya terkena aturan itu); aturan itu dicabut karena negara transaksi sudah tersimpan di `invoice.country`, jadi tidak ada alasan teknis untuk membuangnya.
- **`DCGS*` tidak dihapus.** Setelah dicek isinya, itu barang asli (night light, party bag, kalung anjing), bukan kode administratif.

Akibatnya 5,713 invoice hilang seluruhnya (semua barisnya administratif atau kosong): dari 53,628 menjadi 47,915.

## 2.6 Langkah 5: koreksi nilai (baris tetap ada)

| # | Masalah | Tindakan | Jumlah |
| --- | --- | --- | --- |
| 1 | Price = 0 pada barang asli | Diisi harga rata-rata StockCode yang sama | 709 baris |
| 2 | Price = 0 pada catatan staf (`CHECK`, `FOUND`, `AMAZON`, …) | Ditandai `Loss`, bukan dianggap penjualan | 254 baris |
| 3 | Retur dan write-off hanya terlihat dari prefix `C` / angka negatif | Kolom `status` di invoice (per baris lalu mayoritas per invoice); quantity disimpan selalu positif | 39,544 Completed · 7,405 Cancelled · 966 Loss |
| 4 | Satu StockCode, beberapa ejaan nama | Satu nama katalog = yang paling sering pada baris berharga asli | 1,214 StockCode |
| 5 | SKU tanpa satu pun penjualan berharga | Nama `UNLISTED RETAIL ITEM`, kategori `Uncategorized` | 18 produk |
| 6 | Satu invoice, beberapa timestamp | `invoice_date` = timestamp paling awal | 83 invoice |
| 7 | Satu customer, beberapa negara | `customer.country` = negara mayoritas; `invoice.country` tetap negara transaksi | 13 customer / 29 invoice berbeda |
| 8 | Customer ID berformat float | Diubah menjadi teks tanpa `.0` | semua customer |
| 9 | Harga katalog | `current_unit_price` = median harga jual positif per StockCode | 4,755 produk |

**Aturan status secara rinci.** Baris berprefix `C` menjadi `Cancelled`; baris dengan quantity negatif tanpa `C`, dan baris Price 0 yang tidak bisa dipulihkan, menjadi `Loss` (aturan catatan-`Loss` didahulukan bila keduanya berlaku); sisanya `Completed`. Status ditentukan per baris sebelum quantity diubah menjadi nilai absolut. Header invoice menyimpan **status mayoritas** dari baris-barisnya, sehingga satu baris `Loss` yang minoritas bisa berada di invoice `Completed`. Akibatnya, dari 1.014 baris berharga 0, **974** ada di invoice `Loss` dan **40** di invoice `Completed`.

## 2.7 Langkah 6: akun Guest

Transaksi tanpa Customer ID dikumpulkan ke **satu** akun Guest: `customer_id = '0'`, `customer_type = 'Guest'`. Akun ini menampung 4,036 invoice (228,752 baris) dari 15 negara, termasuk 119 invoice di luar UK. Negara transaksi tetap benar di `invoice.country`, sehingga Q3 dan Q5 tidak terpengaruh; label negara pada profil Guest (`customer.country` = United Kingdom) hanyalah label. Dengan ini `invoice.customer_id` bisa `NOT NULL`. Konsekuensinya, Query 4 (VIP) wajib menyaring `Registered` supaya akun gabungan ini tidak tampil sebagai pembeli terbesar. Kalau kelak dibutuhkan profil per negara, akun Guest bisa dipecah per negara tanpa mengubah skema.

## 2.8 Langkah 7: pecah menjadi 4 tabel dan kolom sintetis

Data flat dipecah menjadi `customer`, `product`, `invoice`, dan `invoice_line`. Atribut `stock_level`, `reorder_level`, dan `last_updated` digabung ke `product`. `invoice_line` tidak memiliki PK sesuai arahan dosen.

Dataset asli **tidak** punya kolom berikut. Semuanya dibuat otomatis, deterministik (hash dari id) atau dengan aturan, sesuai arahan dosen. Tidak ada data pribadi nyata.

| Kolom | Cara dibuat |
| --- | --- |
| `customer_name` | Nama depan dan belakang dari daftar 80 × 80 |
| `email` | `nama.belakang.<customer_id>@example.com` (domain `example.com` tidak pernah sampai ke kotak surat nyata; unik karena memuat id) |
| `phone_number` | Kode negara sesuai `country` + 9 digit deterministik |
| `address`, `city` | Nomor rumah + nama jalan; kota dipilih dari daftar kota sesuai negara |
| `payment_method` | Deterministik per invoice: Credit Card 55%, PayPal 25%, Bank Transfer 15%, Cash 5%; invoice `Loss` selalu `N/A` (hasil: Credit Card 25,690, PayPal 11,826, Bank Transfer 7,146, Cash 2,287, N/A 966) |
| `reorder_level` | Sekitar 2 minggu rata-rata permintaan, dibulatkan ke 10, dibatasi 20–500 (rata-rata 49.9) |
| `category` | Aturan kata kunci pada deskripsi; sisanya `Novelty Gifts` (Novelty Gifts 28.4%, Home Decor 24.1%, Kitchenware 12.6%, Bags & Accessories 11.9%, Party & Seasonal 9.8%, Stationery 8.1%, Garden & Outdoor 3.2%, Toys & Games 1.6%, Uncategorized 0.4%) |
| `stock_level` | Stok awal 1000 per SKU (snapshot, bukan rekonstruksi riwayat) |

## 2.9 Langkah 8: audit kualitas

Sebelum diekspor, `imputer.py` memeriksa: tidak ada nilai kosong, tipe seragam, setiap foreign key punya induk, dan nilai `status`/`payment_method` berada di domain yang diizinkan. Hasil: **ALL QUALITY ASSURANCE AUDITS PASSED (100%)**.

## 2.10 Langkah 9: bangun database

1. `sql/schema.sql` membuat 4 tabel, constraint, index, dan `view_customer_rfm`.
2. Keempat CSV dimuat penuh (urutan induk dulu), lalu `PRAGMA foreign_key_check`: **0 pelanggaran**.
3. `scripts/export_backup.py` membuat file backup (`.db` dan dump `.sql`).
4. `scripts/sync_supabase.py --push` mengirim skema dan data ke Supabase; `scripts/test_supabase.py` memverifikasinya.

---

# 3. Struktur tabel akhir

ERD

![ERD](erd.png)

ERD

### 3.1 customer: 5,877 baris

File CSV: `data/processed/customers.csv`

| Kolom (header) | Tipe | Key |
| --- | --- | --- |
| `customer_id` | VARCHAR(10) | PK |
| `customer_name` | VARCHAR(100) |  |
| `email` | VARCHAR(150) | UNIQUE |
| `phone_number` | VARCHAR(30) |  |
| `address` | VARCHAR(200) |  |
| `city` | VARCHAR(100) |  |
| `customer_type` | VARCHAR(20) |  |
| `country` | VARCHAR(60) |  |

Contoh baris:

| customer_id | customer_name | email | phone_number | address | city | customer_type | country |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | Guest Customer | [guest@example.com](mailto:guest@example.com) | +44 000 000 0000 | Not Provided | Not Provided | Guest | United Kingdom |
| 12346 | Laura Kelly | [laura.kelly.12346@example.com](mailto:laura.kelly.12346@example.com) | +44 966 310 994 | 219 Queen Road | Leeds | Registered | United Kingdom |
| 12347 | Michelle Cox | [michelle.cox.12347@example.com](mailto:michelle.cox.12347@example.com) | +354 721 024 772 | 52 Green Avenue | Kopavogur | Registered | Iceland |
| 12348 | Michelle Garcia | [michelle.garcia.12348@example.com](mailto:michelle.garcia.12348@example.com) | +358 332 367 232 | 119 Mill Way | Helsinki | Registered | Finland |

### 3.2 product: 4,755 baris

File CSV: `data/processed/products.csv`

| Kolom (header) | Tipe | Key |
| --- | --- | --- |
| `stock_code` | VARCHAR(30) | PK |
| `description` | VARCHAR(255) |  |
| `category` | VARCHAR(50) |  |
| `current_unit_price` | DECIMAL(10, 2) |  |
| `stock_level` | INT |  |
| `reorder_level` | INT |  |
| `last_updated` | TIMESTAMP |  |

Contoh baris:

| stock_code | description | category | current_unit_price | stock_level | reorder_level | last_updated |
| --- | --- | --- | --- | --- | --- | --- |
| 10002 | INFLATABLE POLITICAL GLOBE | Novelty Gifts | 0.85 | 1000 | 160 | 2026-11-18 07:14:24 |
| 10002R | ROBOT PENCIL SHARPNER | Toys & Games | 5.17 | 1000 | 20 | 2026-11-18 07:14:24 |
| 10080 | GROOVY CACTUS INFLATABLE | Novelty Gifts | 0.39 | 1000 | 20 | 2026-11-18 07:14:24 |

### 3.3 invoice: 47,915 baris

File CSV: `data/processed/invoices.csv`

| Kolom (header) | Tipe | Key |
| --- | --- | --- |
| `invoice_no` | VARCHAR(20) | PK |
| `invoice_date` | TIMESTAMP |  |
| `customer_id` | VARCHAR(10) | FK → customer |
| `country` | VARCHAR(60) |  |
| `status` | VARCHAR(20) |  |
| `payment_method` | VARCHAR(20) |  |

Contoh baris:

| invoice_no | invoice_date | customer_id | country | status | payment_method |
| --- | --- | --- | --- | --- | --- |
| 489434 | 2009-12-01 07:45:00 | 13085 | United Kingdom | Completed | Credit Card |
| 489435 | 2009-12-01 07:46:00 | 13085 | United Kingdom | Completed | Credit Card |
| 489436 | 2009-12-01 09:06:00 | 13078 | United Kingdom | Completed | Credit Card |

### 3.4 invoice_line: 1,022,975 baris

File CSV: `data/processed/invoice_lines.csv`

| Kolom (header) | Tipe | Key |
| --- | --- | --- |
| `invoice_no` | VARCHAR(20) | FK → invoice; bukan PK |
| `stock_code` | VARCHAR(30) | FK → product; bukan PK |
| `quantity` | INT |  |
| `unit_price_at_sale` | DECIMAL(10, 2) | Harga transaksi per baris |

Tabel `invoice_line` tidak memiliki PK sesuai arahan dosen.

Contoh baris:

| invoice_no | stock_code | quantity | unit_price_at_sale |
| --- | --- | --- | --- |
| 489434 | 85048 | 12 | 6.95 |
| 489434 | 79323P | 12 | 6.75 |
| 489434 | 79323W | 12 | 6.75 |

## 3.5 Ringkasan jumlah baris

| Tabel | Kolom | Baris |
| --- | --- | --- |
| customer | 8 | 5,877 |
| product | 7 | 4,755 |
| invoice | 6 | 47,915 |
| invoice_line | 4 | 1,022,975 |

## 3.6 Integritas referensial

| Relasi | ON DELETE | ON UPDATE | Alasan |
| --- | --- | --- | --- |
| invoice.customer_id → customer | RESTRICT | CASCADE | Customer dengan riwayat transaksi tidak boleh hilang |
| invoice_line.invoice_no → invoice | CASCADE | CASCADE | Baris tidak bermakna tanpa invoicenya |
| invoice_line.stock_code → product | RESTRICT | CASCADE | Produk yang pernah terjual tidak boleh dihapus |

Atribut stok sekarang berada langsung di `product`, jadi tidak ada relasi `inventory` terpisah.

## 3.7 Aturan relasi

| Relasi | Aturan |
| --- | --- |
| customer → invoice | Setiap invoice mengacu pada tepat satu customer; satu customer bisa punya nol atau lebih invoice (pada data, semua customer punya minimal satu) |
| invoice → invoice_line | Setiap baris mengacu pada tepat satu invoice; pada data, setiap invoice punya satu baris atau lebih |
| product → invoice_line | Setiap baris mengacu pada tepat satu produk; satu produk bisa punya nol atau lebih baris (pada data, semua produk pernah terjual) |
 
## 3.8 Justifikasi bisnis atribut dan tabel tambahan

Data sumber hanya berisi 8 kolom log transaksi. Agar tugas terpenuhi, ditambahkan beberapa atribut operasional:

| Tambahan | Alasan | Nilai bisnis |
| --- | --- | --- |
| Atribut stok di `product` (`stock_level`, `reorder_level`, `last_updated`) | File sumber hanya mencatat penjualan masa lalu, bukan stok yang ada di gudang | Mencontohkan pemantauan stok dan batas pesan ulang; angka stok awal bukan saldo gudang historis |
| Kontak dan lokasi customer (`customer_name`, `email`, `phone_number`, `address`, `city`) | Sumber hanya punya `Customer ID` dan negara | Pengiriman, kwitansi digital, dan verifikasi akun; email `UNIQUE` membentuk direktori customer yang realistis |
| `customer_type` (`Registered`/`Guest`) | Banyak transaksi anonim (±22% data) | Transaksi anonim terhubung ke satu profil Guest tanpa mengganggu foreign key, dan analisis loyalitas/VIP tetap bersih |
| `status` dan `payment_method` pada invoice | Sumber tidak mencatat pembayaran dan mencampur penjualan dengan retur | Pembatalan dan write-off tercatat tanpa menghapus riwayat; rekonsiliasi per metode pembayaran |
| `current_unit_price` (product) terpisah dari `unit_price_at_sale` (invoice_line) | Harga produk dan harga transaksi memiliki fungsi berbeda | Perubahan harga produk tidak menulis ulang harga transaksi; `current_unit_price` pada dataset ini adalah median historis, bukan harga katalog live |

## 3.9 Asal tiap kolom

Hanya kolom bertanda **Asli** yang berasal dari data sumber; sisanya turunan atau sintetis, sehingga laporan yang memakainya perlu menyebut asalnya.

| Tabel | Kolom | Asal | Keterangan |
| --- | --- | --- | --- |
| customer | `customer_id` | Asli | ID sumber; `0` untuk Guest |
| customer | `customer_name`, `email`, `phone_number`, `address`, `city` | Sintetis | Dibuat deterministik; bukan data pribadi nyata |
| customer | `customer_type` | Turunan | `Registered` bila ada ID sumber, selain itu `Guest` |
| customer | `country` | Turunan | Negara modus customer; Guest = United Kingdom (hanya label) |
| product | `stock_code` | Asli | Dirapikan (trim, huruf besar) |
| product | `description` | Turunan | Nama katalog modus, atau `UNLISTED RETAIL ITEM` |
| product | `category` | Turunan | Aturan kata kunci pada deskripsi |
| product | `current_unit_price` | Turunan | Median harga jual positif per SKU (proksi, bukan harga katalog yang teramati) |
| product | `stock_level` | Sintetis | Stok awal 1000 per SKU; bukan saldo gudang historis |
| product | `reorder_level` | Turunan | Sekitar 2 minggu permintaan teramati, dibulatkan ke 10, batas 20–500 |
| product | `last_updated` | Waktu proses | Cap waktu saat pipeline dijalankan |
| invoice | `invoice_no`, `country` | Asli | Negara = negara transaksi |
| invoice | `invoice_date` | Asli | Timestamp paling awal per invoice |
| invoice | `customer_id` | Asli | ID sumber, atau `0` untuk transaksi anonim |
| invoice | `status` | Turunan | Status mayoritas baris (Completed/Cancelled/Loss) |
| invoice | `payment_method` | Sintetis | Deterministik dari nomor invoice; invoice `Loss` = `N/A` |
| invoice_line | `invoice_no`, `stock_code` | Asli | Foreign key |
| invoice_line | `quantity` | Asli | Disimpan sebagai nilai absolut; arah dari `invoice.status` |
| invoice_line | `unit_price_at_sale` | Asli/diimputasi | Nilai sumber `Price`; 709 harga nol barang asli diimputasi dengan rata-rata SKU |

## 3.10 Catatan normalisasi

- **1NF:** detail produk dan pesanan yang berulang di file sumber kini berupa kolom atomik dan satu baris per item invoice.
- **Kunci `invoice_line`:** tabel ini tidak memiliki PK sesuai arahan dosen; pasangan `(invoice_no, stock_code)` juga bisa berulang. Karena itu, baris detail yang identik tidak dapat dibedakan satu per satu.
- **3NF:** data deskriptif produk disimpan sekali di `product`, profil customer di `customer`, dan nilai tingkat invoice di `invoice`. Agregat RFM dihitung oleh `view_customer_rfm`, bukan disimpan di baris customer.
- `unit_price_at_sale` menyimpan harga transaksi, sedangkan `current_unit_price` adalah median harga historis per SKU; mengubah yang kedua tidak menulis ulang baris invoice historis.
- `customer.country` adalah nilai turunan yang bergantung pada `customer_id` (profil), sedangkan `invoice.country` adalah fakta transaksi; keduanya sengaja dipertahankan karena artinya berbeda.

---

# 4. Query dan output

Semua query dijalankan **berurutan seperti di `sql/queries.sql`** pada hasil pipeline. Output di bawah adalah hasil eksekusi nyata pada `data/retail.db` (salinan SQLite yang dibangun dari `sql/schema.sql` dan CSV); logika SQL-nya sama dengan versi PostgreSQL. Karena Q2 dijalankan sebelum Q3, invoice `536365` sudah `Cancelled` saat Q3 dihitung.

## 4.1 Query 1: kenaikan harga 8% untuk produk di bawah 5,00

**Preview** (simulasi, belum mengubah data):

```sql
select
    stock_code,
    description,
    current_unit_price as old_price,
    round(current_unit_price * 1.08, 2) as simulated_new_price,
    round(current_unit_price * 0.08, 2) as price_delta
from product
where current_unit_price < 5.00
order by current_unit_price desc;
```

Output: 3,859 baris, 10 teratas:

| stock_code | description | old_price | simulated_new_price | price_delta |
| --- | --- | --- | --- | --- |
| 23625 | SET 6 CARDS SPARKLY REINDEER 17262 | 4.99 | 5.39 | 0.40 |
| 90081C | LILY BROOCH OLIVE COLOUR | 4.98 | 5.38 | 0.40 |
| 90122A | PINK CRYSTAL+GLASS BRACELET | 4.98 | 5.38 | 0.40 |
| 90135 | ORANGE/WHT/FUSCHIA STONES NECKLACE | 4.98 | 5.38 | 0.40 |
| 90141B | IVORY PENDANT TRIPLE SHELL NECKLACE | 4.98 | 5.38 | 0.40 |
| 90158 | ST TROPEZ NECKLACE | 4.98 | 5.38 | 0.40 |
| 90161A | ANT COPPER RED BOUDICCA BRACELET | 4.98 | 5.38 | 0.40 |
| 90161B | ANT COPPER TURQ BOUDICCA BRACELET | 4.98 | 5.38 | 0.40 |
| 90161C | ANT COPPER LIME BOUDICCA BRACELET | 4.98 | 5.38 | 0.40 |
| 90161D | ANT COPPER PINK BOUDICCA BRACELET | 4.98 | 5.38 | 0.40 |

**Update:**

```sql
UPDATE product
SET current_unit_price = ROUND(current_unit_price * 1.08, 2)
WHERE current_unit_price < 5.00;
```

Output: **3,859 baris diubah**. Contoh sebelum dan sesudah:

| stock_code | description | harga lama | harga baru |
| --- | --- | --- | --- |
| 23625 | SET 6 CARDS SPARKLY REINDEER 17262 | 4.99 | 5.39 |
| 90081C | LILY BROOCH OLIVE COLOUR | 4.98 | 5.38 |
| 90122A | PINK CRYSTAL+GLASS BRACELET | 4.98 | 5.38 |
| 90135 | ORANGE/WHT/FUSCHIA STONES NECKLACE | 4.98 | 5.38 |
| 90141B | IVORY PENDANT TRIPLE SHELL NECKLACE | 4.98 | 5.38 |

Jumlah produk berharga di bawah 5,00 turun dari 3,859 menjadi 3,682, karena 177 produk melewati batas setelah naik 8%. Harga historis di `invoice_line.unit_price_at_sale` tidak berubah.

## 4.2 Query 2: pembatalan pesanan tanpa menghapus riwayat

**Cek pesanan sebelum dibatalkan:**

```sql
SELECT
    i.invoice_no,
    i.invoice_date,
    i.customer_id,
    i.status,
    COUNT(*) AS total_items,
    ROUND(SUM(l.quantity * l.unit_price_at_sale), 2) AS order_total
FROM invoice i
JOIN invoice_line l ON i.invoice_no = l.invoice_no
WHERE i.invoice_no = '536365'
GROUP BY i.invoice_no, i.invoice_date, i.customer_id, i.status;
```

Output:

| invoice_no | invoice_date | customer_id | status | total_items | order_total |
| --- | --- | --- | --- | --- | --- |
| 536365 | 2010-12-01 08:26:00 | 17850 | Completed | 7 | 139.12 |

**Batalkan:**

```sql
UPDATE invoice
SET status = 'Cancelled'
WHERE invoice_no = '536365'
  AND status = 'Completed';
```

Output: **1 baris diubah**. Cek status:

```sql
SELECT invoice_no, customer_id, status
FROM invoice
WHERE invoice_no = '536365';
```

Output:

| invoice_no | customer_id | status |
| --- | --- | --- |
| 536365 | 17850 | Cancelled |

Baris di `invoice_line` tetap ada, sehingga jejak audit terjaga.

## 4.3 Query 3: pendapatan dan invoice Completed per negara

```sql
SELECT
    i.country,
    COUNT(DISTINCT i.invoice_no) AS total_completed_invoices,
    ROUND(SUM(l.quantity * l.unit_price_at_sale), 2) AS total_sales_revenue,
    ROUND(AVG(l.quantity * l.unit_price_at_sale), 2) AS avg_line_value
FROM invoice i
JOIN invoice_line l ON i.invoice_no = l.invoice_no
WHERE i.status = 'Completed'
GROUP BY i.country
ORDER BY total_sales_revenue DESC;
```

Output: 43 negara, diurutkan dari pendapatan tertinggi:

| country | total_completed_invoices | total_sales_revenue | avg_line_value |
| --- | --- | --- | --- |
| United Kingdom | 36,210 | 17,716,602.07 | 19.17 |
| EIRE | 581 | 624,259.93 | 36.90 |
| Netherlands | 217 | 550,803.81 | 110.47 |
| Germany | 753 | 383,414.82 | 24.28 |
| France | 598 | 311,090.29 | 23.64 |
| Australia | 89 | 168,912.29 | 94.58 |
| Spain | 144 | 97,821.75 | 27.47 |
| Switzerland | 85 | 94,033.38 | 30.64 |
| Sweden | 99 | 86,319.14 | 67.17 |
| Denmark | 42 | 67,422.69 | 89.18 |
| Belgium | 143 | 56,993.17 | 19.57 |
| Portugal | 85 | 47,338.27 | 19.65 |
| Channel Islands | 54 | 44,030.33 | 28.52 |
| Japan | 33 | 43,023.91 | 91.93 |
| Norway | 39 | 38,596.68 | 30.54 |
| Italy | 59 | 28,937.50 | 20.51 |
| Finland | 54 | 25,180.10 | 25.56 |
| Cyprus | 35 | 24,484.26 | 21.63 |
| Austria | 40 | 20,297.01 | 22.86 |
| Greece | 18 | 18,711.19 | 28.65 |
| Hong Kong | 9 | 13,666.45 | 39.38 |
| Singapore | 8 | 13,158.16 | 39.63 |
| Israel | 10 | 11,328.81 | 30.95 |
| Unspecified | 24 | 10,927.16 | 14.61 |
| United Arab Emirates | 12 | 10,273.23 | 22.24 |
| Poland | 28 | 10,214.29 | 20.51 |
| USA | 16 | 7,920.01 | 19.60 |
| Iceland | 8 | 4,921.53 | 22.17 |
| Lithuania | 6 | 4,892.68 | 31.77 |
| Malta | 7 | 4,757.34 | 17.17 |
| Canada | 7 | 4,332.10 | 19.08 |
| RSA | 3 | 3,369.03 | 20.30 |
| Bahrain | 10 | 3,109.79 | 25.08 |
| Thailand | 2 | 3,070.54 | 40.40 |
| Lebanon | 2 | 1,905.58 | 33.43 |
| Brazil | 2 | 1,411.87 | 15.02 |
| Bermuda | 1 | 1,253.14 | 36.86 |
| European Community | 3 | 1,159.25 | 20.34 |
| Korea | 2 | 1,118.51 | 21.10 |
| Czech Republic | 2 | 786.74 | 32.78 |
| West Indies | 1 | 536.41 | 9.93 |
| Saudi Arabia | 1 | 145.92 | 16.21 |
| Nigeria | 1 | 112.57 | 3.88 |

## 4.4 Query 4: customer dengan belanja di atas rata-rata (subquery)

```sql
SELECT
    c.customer_id,
    c.customer_name,
    c.email,
    c.phone_number,
    c.city,
    c.customer_type,
    c.country,
    ROUND(SUM(l.quantity * l.unit_price_at_sale), 2) AS customer_total_spend
FROM customer c
JOIN invoice i ON c.customer_id = i.customer_id
JOIN invoice_line l ON i.invoice_no = l.invoice_no
WHERE i.status = 'Completed' AND c.customer_type = 'Registered'
GROUP BY c.customer_id, c.customer_name, c.email, c.phone_number, c.city, c.customer_type, c.country
HAVING SUM(l.quantity * l.unit_price_at_sale) > (
    SELECT AVG(customer_spend)
    FROM (
        SELECT SUM(sub_l.quantity * sub_l.unit_price_at_sale) AS customer_spend
        FROM invoice sub_i
        JOIN invoice_line sub_l ON sub_i.invoice_no = sub_l.invoice_no
        JOIN customer sub_c ON sub_i.customer_id = sub_c.customer_id
        WHERE sub_i.status = 'Completed' AND sub_c.customer_type = 'Registered'
        GROUP BY sub_i.customer_id
    ) AS all_customers_summary
)
ORDER BY customer_total_spend DESC;
```

Output: **1,163 customer** di atas rata-rata belanja 2,918.47; 15 teratas:

| customer_id | customer_name | email | phone_number | city | customer_type | country | customer_total_spend |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 18102 | Jennifer Smith | [jennifer.smith.18102@example.com](mailto:jennifer.smith.18102@example.com) | +44 512 971 526 | Bristol | Registered | United Kingdom | 580,987.04 |
| 14646 | Laura Walker | [laura.walker.14646@example.com](mailto:laura.walker.14646@example.com) | +31 544 363 581 | Amsterdam | Registered | Netherlands | 527,781.92 |
| 14156 | Margaret Nelson | [margaret.nelson.14156@example.com](mailto:margaret.nelson.14156@example.com) | +353 536 156 320 | Waterford | Registered | EIRE | 303,069.88 |
| 14911 | Edward Richardson | [edward.richardson.14911@example.com](mailto:edward.richardson.14911@example.com) | +353 780 521 957 | Limerick | Registered | EIRE | 272,959.39 |
| 17450 | Mark Sanchez | [mark.sanchez.17450@example.com](mailto:mark.sanchez.17450@example.com) | +44 842 513 652 | Newcastle | Registered | United Kingdom | 245,788.65 |
| 13694 | Daniel Gutierrez | [daniel.gutierrez.13694@example.com](mailto:daniel.gutierrez.13694@example.com) | +44 486 277 060 | Manchester | Registered | United Kingdom | 195,640.69 |
| 17511 | Betty Kelly | [betty.kelly.17511@example.com](mailto:betty.kelly.17511@example.com) | +44 789 178 812 | Liverpool | Registered | United Kingdom | 172,132.87 |
| 16446 | Larry Adams | [larry.adams.16446@example.com](mailto:larry.adams.16446@example.com) | +44 908 497 099 | Newcastle | Registered | United Kingdom | 168,472.50 |
| 16684 | Amy Campbell | [amy.campbell.16684@example.com](mailto:amy.campbell.16684@example.com) | +44 596 781 945 | Birmingham | Registered | United Kingdom | 147,142.77 |
| 12415 | Betty Carter | [betty.carter.12415@example.com](mailto:betty.carter.12415@example.com) | +61 836 980 962 | Sydney | Registered | Australia | 145,116.49 |
| 15061 | Susan Evans | [susan.evans.15061@example.com](mailto:susan.evans.15061@example.com) | +44 485 046 713 | Bristol | Registered | United Kingdom | 126,387.57 |
| 15311 | Ryan Garcia | [ryan.garcia.15311@example.com](mailto:ryan.garcia.15311@example.com) | +44 439 398 175 | Liverpool | Registered | United Kingdom | 114,671.42 |
| 13089 | Sharon Hernandez | [sharon.hernandez.13089@example.com](mailto:sharon.hernandez.13089@example.com) | +44 858 358 709 | Manchester | Registered | United Kingdom | 113,487.01 |
| 16029 | Scott Gomez | [scott.gomez.16029@example.com](mailto:scott.gomez.16029@example.com) | +44 175 687 963 | London | Registered | United Kingdom | 109,620.87 |
| 17949 | Sandra Clark | [sandra.clark.17949@example.com](mailto:sandra.clark.17949@example.com) | +44 493 952 386 | London | Registered | United Kingdom | 107,833.48 |

Akun Guest sengaja tidak disertakan karena merupakan gabungan banyak pembeli.

## 4.5 Query 5: produk yang tidak pernah dibeli Jerman tetapi dibeli minimal 2 negara lain

```sql
SELECT
    p.stock_code,
    p.description,
    p.current_unit_price,
    COUNT(DISTINCT i.country) AS purchasing_countries_count
FROM product p
JOIN invoice_line l ON p.stock_code = l.stock_code
JOIN invoice i ON l.invoice_no = i.invoice_no
WHERE i.status = 'Completed' AND p.stock_code NOT IN (
      SELECT DISTINCT sub_l.stock_code
      FROM invoice sub_i
      JOIN invoice_line sub_l ON sub_i.invoice_no = sub_l.invoice_no
      WHERE sub_i.country = 'Germany' AND sub_i.status = 'Completed'
  )
GROUP BY
    p.stock_code,
    p.description,
    p.current_unit_price
HAVING COUNT(DISTINCT i.country) >= 2
ORDER BY purchasing_countries_count DESC, p.stock_code ASC;
```

Output: **1,505 produk**; 15 teratas:

| stock_code | description | current_unit_price | purchasing_countries_count |
| --- | --- | --- | --- |
| 21888 | BINGO SET | 4.05 | 19 |
| 21912 | VINTAGE SNAKES & LADDERS | 4.05 | 19 |
| 22623 | BOX OF VINTAGE JIGSAW BLOCKS | 5.35 | 14 |
| 22361 | GLASS JAR DAISY FRESH COTTON WOOL | 3.19 | 13 |
| 85150 | LADIES & GENTLEMEN METAL SIGN | 2.75 | 13 |
| 20970 | PINK FLORAL FELTCRAFT SHOULDER BAG | 4.05 | 12 |
| 21107 | CREAM SLICE FLANNEL PINK SPOT | 3.19 | 12 |
| 85184C | S/4 VALENTINE DECOUPAGE HEART BOX | 3.19 | 12 |
| 20969 | RED FLORAL FELTCRAFT SHOULDER BAG | 4.05 | 11 |
| 21111 | SWISS ROLL TOWEL, CHOCOLATE SPOTS | 3.19 | 11 |
| 21172 | PARTY METAL SIGN | 1.57 | 11 |
| 21181 | PLEASE ONE PERSON METAL SIGN | 2.27 | 11 |
| 23128 | FELTCRAFT BOY JEAN-PAUL KIT | 5.35 | 11 |
| 23341 | PINK DINER WALL CLOCK | 8.50 | 11 |
| 48111 | DOORMAT 3 SMILEY CATS | 7.49 | 11 |

---

# 5. Fitur lanjutan (`sql/advanced.sql`)

Output di bagian ini dihasilkan dengan logika yang sama pada database lokal (setara dengan versi PL/pgSQL); fungsi dan trigger aslinya diuji di Supabase lewat `scripts/test_supabase.py`.

## 5.1 Trigger stok otomatis

Arah perubahan stok ditentukan status invoice: **Completed** mengurangi, **Cancelled** (retur) menambah, **Loss** mengurangi. Trigger dibuat setelah data diimpor, sehingga riwayat tidak diputar ulang. Trigger bersifat statement-level (`REFERENCING NEW TABLE`), jadi insert banyak baris sekaligus diproses dalam satu UPDATE ke `product`.

```sql
-- Keep product stock synchronized for multi-row inserts.
-- A sale or write-off decreases stock; a cancellation credit increases it.
CREATE OR REPLACE FUNCTION fn_trg_update_inventory()
RETURNS TRIGGER AS $$
BEGIN
    UPDATE product p
    SET stock_level = p.stock_level + movements.quantity,
        last_updated = CURRENT_TIMESTAMP
    FROM (
        SELECT l.stock_code,
               SUM(CASE
                       WHEN i.status = 'Cancelled' THEN l.quantity
                       WHEN i.status IN ('Completed', 'Loss') THEN -l.quantity
                       ELSE 0
                   END) AS quantity
        FROM inserted_lines l
        JOIN invoice i ON i.invoice_no = l.invoice_no
        GROUP BY l.stock_code
    ) movements
    WHERE p.stock_code = movements.stock_code
      AND movements.quantity <> 0;

    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_update_inventory ON invoice_line;

CREATE TRIGGER trg_update_inventory
AFTER INSERT ON invoice_line
REFERENCING NEW TABLE AS inserted_lines
FOR EACH STATEMENT
EXECUTE FUNCTION fn_trg_update_inventory();
```

Demo: satu baris 10 unit pada produk `85123A` untuk tiap status.

| invoice | status | qty | stok sebelum | stok sesudah | perubahan |
| --- | --- | --- | --- | --- | --- |
| DEMO-SALE | Completed | 10 | 1000 | 990 | -10 |
| DEMO-RETURN | Cancelled | 10 | 990 | 1000 | +10 |
| DEMO-LOSS | Loss | 10 | 1000 | 990 | -10 |

## 5.2 Trigger opsional: pembatalan lewat UPDATE mengembalikan stok

```sql
-- Restore stock only when a previously completed invoice is cancelled.
CREATE OR REPLACE FUNCTION fn_trg_restore_inventory_on_cancel()
RETURNS TRIGGER AS $$
BEGIN
    UPDATE product p
    SET stock_level = p.stock_level + cancelled.quantity,
        last_updated = CURRENT_TIMESTAMP
    FROM (
        SELECT l.stock_code, SUM(l.quantity) AS quantity
        FROM previous_invoices old_i
        JOIN updated_invoices new_i ON new_i.invoice_no = old_i.invoice_no
        JOIN invoice_line l ON l.invoice_no = new_i.invoice_no
        WHERE old_i.status = 'Completed'
          AND new_i.status = 'Cancelled'
        GROUP BY l.stock_code
    ) cancelled
    WHERE p.stock_code = cancelled.stock_code;

    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_restore_inventory_on_cancel ON invoice;

CREATE TRIGGER trg_restore_inventory_on_cancel
AFTER UPDATE ON invoice
REFERENCING OLD TABLE AS previous_invoices NEW TABLE AS updated_invoices
FOR EACH STATEMENT
EXECUTE FUNCTION fn_trg_restore_inventory_on_cancel();
```

Demo: membatalkan invoice `536365` (7 produk) mengembalikan seluruh quantity ke stok.

| stock_code | qty di invoice | stok sebelum | stok sesudah | perubahan |
| --- | --- | --- | --- | --- |
| 21730 | 6 | 1000 | 1006 | +6 |
| 22752 | 2 | 1000 | 1002 | +2 |
| 71053 | 6 | 1000 | 1006 | +6 |
| 84029E | 6 | 1000 | 1006 | +6 |
| 84029G | 6 | 1000 | 1006 | +6 |
| 84406B | 8 | 1000 | 1008 | +8 |
| 85123A | 6 | 1000 | 1006 | +6 |

## 5.3 Fungsi `GetCustomerInvoiceHistory`

```sql
-- Return one row per invoice, including invoices with no detail rows.
CREATE OR REPLACE FUNCTION GetCustomerInvoiceHistory(p_customer_id VARCHAR(10))
RETURNS TABLE (
    invoice_no          VARCHAR(20),
    invoice_date        TIMESTAMP,
    status              VARCHAR(20),
    country             VARCHAR(60),
    total_line_items    BIGINT,
    total_invoice_value NUMERIC(12, 2)
) LANGUAGE sql STABLE AS $$
    SELECT i.invoice_no,
           i.invoice_date,
           i.status,
           i.country,
           COUNT(l.invoice_no) AS total_line_items,
           ROUND(COALESCE(SUM(l.quantity * l.unit_price_at_sale), 0), 2) AS total_invoice_value
    FROM invoice i
    LEFT JOIN invoice_line l ON l.invoice_no = i.invoice_no
    WHERE i.customer_id = p_customer_id
    GROUP BY i.invoice_no, i.invoice_date, i.status, i.country
    ORDER BY i.invoice_date DESC;
$$;
```

Pemanggilan (ID berupa teks, jadi pakai tanda kutip): `SELECT * FROM GetCustomerInvoiceHistory('12346');`

| invoice_no | invoice_date | status | country | total_line_items | total_invoice_value |
| --- | --- | --- | --- | --- | --- |
| C541433 | 2011-01-18 10:17:00 | Cancelled | United Kingdom | 1 | 77,183.60 |
| 541431 | 2011-01-18 10:01:00 | Completed | United Kingdom | 1 | 77,183.60 |
| 513774 | 2010-06-28 13:53:00 | Completed | United Kingdom | 19 | 142.31 |
| 499763 | 2010-03-02 13:08:00 | Completed | United Kingdom | 5 | 27.05 |

Contoh lain, customer `12347`:

| invoice_no | invoice_date | status | country | total_line_items | total_invoice_value |
| --- | --- | --- | --- | --- | --- |
| 581180 | 2011-12-07 15:52:00 | Completed | Iceland | 11 | 224.82 |
| 573511 | 2011-10-31 12:25:00 | Completed | Iceland | 47 | 1,294.32 |
| 562032 | 2011-08-02 08:48:00 | Completed | Iceland | 22 | 584.91 |
| 556201 | 2011-06-09 13:01:00 | Completed | Iceland | 18 | 382.52 |
| 549222 | 2011-04-07 10:43:00 | Completed | Iceland | 24 | 636.25 |
| 542237 | 2011-01-26 14:30:00 | Completed | Iceland | 29 | 475.39 |
| 537626 | 2010-12-07 14:57:00 | Completed | Iceland | 31 | 711.79 |
| 529924 | 2010-10-31 14:20:00 | Completed | Iceland | 40 | 611.53 |

## 5.4 View `view_customer_rfm`

Pembelian pertama/terakhir dan total belanja dihitung saat dibaca, bukan disimpan, sehingga tidak pernah basi.

```sql
SELECT customer_id, customer_name, city, country, first_purchase_date, last_purchase_date, total_completed_invoices, total_lifetime_spend
FROM view_customer_rfm
ORDER BY total_lifetime_spend DESC
LIMIT 8;
```

| customer_id | customer_name | city | country | first_purchase_date | last_purchase_date | total_completed_invoices | total_lifetime_spend |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | Guest Customer | Not Provided | United Kingdom | 2009-12-01 11:49:00 | 2011-12-09 10:26:00 | 2,947 | 3,480,849.32 |
| 18102 | Jennifer Smith | Bristol | United Kingdom | 2009-12-01 09:24:00 | 2011-12-09 11:50:00 | 145 | 580,987.04 |
| 14646 | Laura Walker | Amsterdam | Netherlands | 2009-12-02 16:52:00 | 2011-12-08 12:12:00 | 146 | 527,781.92 |
| 14156 | Margaret Nelson | Waterford | EIRE | 2009-12-01 12:30:00 | 2011-11-30 10:54:00 | 144 | 303,069.88 |
| 14911 | Edward Richardson | Limerick | EIRE | 2009-12-01 11:41:00 | 2011-12-08 15:54:00 | 373 | 272,959.39 |
| 17450 | Mark Sanchez | Newcastle | United Kingdom | 2010-09-27 16:59:00 | 2011-12-01 13:29:00 | 51 | 245,788.65 |
| 13694 | Daniel Gutierrez | Manchester | United Kingdom | 2009-12-04 15:26:00 | 2011-12-06 09:32:00 | 143 | 195,640.69 |
| 17511 | Betty Kelly | Liverpool | United Kingdom | 2009-12-02 10:52:00 | 2011-12-07 10:12:00 | 60 | 172,132.87 |

Akun Guest di view yang sama:

| customer_id | customer_name | customer_type | first_purchase_date | last_purchase_date | total_completed_invoices | total_lifetime_spend |
| --- | --- | --- | --- | --- | --- | --- |
| 0 | Guest Customer | Guest | 2009-12-01 11:49:00 | 2011-12-09 10:26:00 | 2,947 | 3,480,849.32 |

---

# 6. Pengujian dan verifikasi

| Pengujian | Hasil |
| --- | --- |
| Audit pipeline (null, tipe, integritas referensial, domain `status`/`payment_method`) | Lolos, 1,022,975 baris |
| `scripts/verify_data.py` | Lolos |
| Memuat seluruh CSV ke `schema.sql` (build SQLite lokal, constraint aktif) | 0 pelanggaran foreign key |
| `sql/queries.sql` (seluruh statement) | Berjalan tanpa error (output di bagian 4) |
| Trigger: penjualan, retur, dan write-off masing-masing 10 unit | −10 / +10 / −10 |
| Pipeline dijalankan dua kali pada input yang sama | CSV identik (kecuali `product.last_updated`) |
- [ ]  Hasil `scripts/test_supabase.py` pada Supabase (tempel screenshot setelah dijalankan)

# 7. Menjalankan ulang

```powershell
python -m pip install pandas rich pyarrow openpyxl psycopg2-binary python-dotenv
python imputer.py --all                   # data mentah -> data/processed + audit
python scripts\build_retail_db.py         # data/retail.db dari sql/schema.sql
python scripts\verify_data.py
python scripts\export_backup.py           # backup/
python scripts\sync_supabase.py --test    # SUPABASE_DB_URL ada di .env
python scripts\sync_supabase.py --push
python scripts\test_supabase.py
```

Jangan membuka CSV di Excel: pemisah, format tanggal, dan nol di depan ID (mis. `customer_id`) akan berubah.

# 8. Asumsi dan keterbatasan

- Kolom sintetis (bagian 2.8) bukan data nyata; `category` hasil aturan kata kunci dan masih bisa disetel.
- `stock_level` awal 1000 adalah snapshot, bukan rekonstruksi riwayat stok.
- Q3 dan Q5 memakai negara pada invoice (negara transaksi), bukan negara utama customer.
- Q4 tidak menyertakan akun Guest karena merupakan gabungan banyak pembeli.
- Akun Guest menampung transaksi anonim dari semua negara; negara transaksi tersimpan di `invoice.country`, sedangkan label negara pada profil Guest hanyalah label.
- Nilai uang mengikuti dataset asli (tanpa konversi mata uang).
- Opsi CLI untuk ID guest di `imputer.py` belum berpengaruh: fungsi pembersihan selalu memetakan ID kosong ke `0`, jadi semua file hasil memakai `0` apa pun opsinya.
- Urutan deployment penting: bila trigger stok sudah aktif saat baris invoice historis dimuat, trigger akan mengubah stok awal. Karena itu `schema.sql` dan import data dijalankan lebih dulu, baru `advanced.sql`.
- Data sumber tidak memuat kontak customer, metode pembayaran, stok di gudang, maupun harga katalog saat ini; laporan yang memakai kolom-kolom itu harus menyebutnya sintetis atau turunan.
- Satu baris `Loss` yang minoritas bisa berada di invoice `Completed` (lihat aturan status di bagian 2.6).
