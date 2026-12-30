[← README](../README.md)

# Model yazdırma

**Yazdır** sekmesi `.stl`, `.obj`, `.3mf` (tek nesne) veya `.gcode` dosyası alır:

1. Model tablanın üzerinde görünür. Sağ ön köşe (X 246–256, Y 0–20) boş bırakılır.
2. Uygulama; ElegooSlicer profillerine, parçanın şekline, seçilen yuvadaki filamente ve amaca (hızlı taslak, normal, sağlam) göre ayar önerir ve nedenini kısaca yazar.
3. **Dilimle**, ElegooSlicer'ın komut satırını arka planda çalıştırır; bu yüzden ElegooSlicer kurulu olmalıdır. Ardından katmanlar, süre, ağırlık ve destekler gösterilir. **Tabla** satırı tablayı gizler, **Alttan** alt yüzü ve ilk katmanı gösterir.
4. G-code gönderilmeden önce tabla türü, ayrılmış köşe ve malzeme açısından denetlenir. **Yazdır** onay ister, dosyayı yükler ve baskıyı başlatır.

## Test baskısı

Durum sekmesindeki **Test baskısı**, yazıcıyı tek tıkla ve onay sormadan dener; bu yüzden tabla boş olmalıdır. Uygulama, düğmenin üstünde seçilen CANVAS yuvası için (başka yuva seçilmezse etkin olan) küçük bir parça dilimler: taban, iki kule, 45° çıkıntı ve köprü; PLA ile yaklaşık 15 dakika. Işığı açar, kamerayı büyütür, dosyayı yükler ve baskıyı başlatır. Başlatma komutu gönderilene kadar iptal edilebilir. Baskı sürerken kart, her adımda neye bakılacağını söyler ve o anın kamera görüntüsünü saklar. Baskıyı uygulama değil, sen değerlendirirsin. Görüntüler kart kapatılana ya da uygulamadan çıkılana kadar durur.

Baskı için ısıtmalı tabla ölçümü hiç çalışmaz: seçenek kapalı kalır ve her `BED_MESH_CALIBRATE` satırı yorum satırına çevrilir.

**Yapay zeka ile iyileştir**, varsa Apple'ın cihaz üzerindeki modelini kullanır. Yoksa kurulu `claude` komutunu kendi oturumuyla kullanır ve önce Mac'ten hangi verinin çıkacağını gösterir: ölçüler ve ayarlar, model dosyası asla. Yanıtlar yalnızca listelenen ayarları güvenli sınırlar içinde değiştirebilir, gerisi yok sayılır. Yapay zeka olmadan da kurallar çalışır. Bu özellik API anahtarı istemez.
