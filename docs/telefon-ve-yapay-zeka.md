[← README](../README.md)

# Telefon ve yapay zeka takibi

… menüsünden **Telefon ve yapay zeka takibi**'ni aç. Mac açık, yazıcının ağında ve uygulama çalışır durumda kalmalıdır; baskı sırasında Mac uykuya geçmez.

- **Telefon:** [`mobile/`](../mobile/README.md) içindeki iOS ve Android uygulaması kamerayı, üzerinde yazıcının durumu ve yapay zekanın sonucuyla birlikte gösterir; ilerleme, sıcaklıklar ve uyarılar da görünür. [`relay/`](../relay/README.md) içindeki kendi röle sunucun (Laravel Reverb) sayesinde sabit IP olmadan her yerden çalışır. Sunucunun adresini ve kurulum anahtarını bir kez gir, sonra QR kodu telefonla okut. Kamera görüntüsü yalnızca bir telefon izlerken yüklenir, saniyede yaklaşık 3 kare. Telefon yalnızca izler. Anlık bildirim yoktur: durum, telefon uygulaması açıkken görünür.
- **Yapay zeka takibi:** Gemini API anahtarı girilince hatalı baskıyı Gemini arar; telefon uygulaması gerekmez:
  - yazıcı ısınırken, eksenleri sıfırlarken ya da duraklatılmışken bakılmaz;
  - ilk 15 dakikada ve ilk 3 katman daha uzun sürerse o süre boyunca (en fazla 45 dakika) 2 dakikada bir bakılır;
  - sonra her şey yolundaysa 5, 10, 20 ve en fazla 30 dakikada bir; 10 saatte yaklaşık 30 kontrol;
  - şüphe bir dakika sonra yeniden kontrol edilir ve ancak ikinci görüntü de gösterirse sorun sayılır;
  - hatalar ve karanlık görüntüler kontrolleri sıklaştırmaz, seyrekleştirir.

  Yalnızca haber verir; baskıyı asla duraklatmaz veya durdurmaz. Her kontrolde Google'a bir görüntü ve ilerleme bilgisi gönderilir. Anahtar macOS Anahtar Zinciri'nde saklanır.
- İkisi için de tek kamera kullanılır; başka biri seçilmezse yazıcının kendi kamerası. Diğer kameraların görüntüleri gönderilmez.
