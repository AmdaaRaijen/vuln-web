# Skenario Serangan Web

Pada tahun pelajaran 2026/2027 "SMA Nawa Prakarsa" telah menerima 500 pendaftar yang join pada 10 Mei 2026. Tiap siswa akan berikan akun untuk website belajar mengajar dengan default password "Prakasa2026!!" tiap siswa dihimbau untuk segera mengganti password nya. Pada website ini, siswa dapat search pelajaran yang diingin kan dan melihat materi di dalamnya.

Dika Pelajar kelas 10 SMA dengan NIS (nomor induk sekolah) 2026050027 telah belajar materi kemananan digital dari SMP. Sehingga dia segera merubah passwordnya setelah dia mendapatkan akun sekolah dia.

Website ini sudah online dengan URL:
https://lab.amda23.my.id

Serangan disini dapat dipetakan menggunakan Framework Mitre ATT&CK Sebagai Berikut:

1. Initial Access - Exploit Public-Facing Application
2. Credential Access - Brute Force
3. Execution - Command and Scripting Interpreter
4. Persistence - Server Software Component: Web Shell
dll

Disini akan dibagi menjadi 3 fase

1. Brute force - Aryansyah
2. SQL Injection - Guruh
3. File Upload - Bintang


Jadi berdasarkan skenario yang ada. Aryansyah akan melakukan bruteforce untuk mendapatkan akun siswa. Akun yang sudah berhasil didapatkan akan diberikan ke Guruh untuk lanjut eksekusi SQL Injection. Tujuan SQL Injection ini adalah untuk mendapatkan akun administrator. Setelah mendapatkan akun administrator maka akun diserahkan ke Bintang untuk eksekusi selanjutnya yaitu webshell file upload dan RCE.

