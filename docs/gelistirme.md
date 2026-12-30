[← README](../README.md)

# Geliştirme

## Kaynaktan derleme

Xcode Command Line Tools (`swiftc`, Swift 6) gerekir. Üçüncü taraf paket yoktur.

```bash
bash build.sh
open "build/3D Print.app"
```

`build.sh`, `Sources/` altındaki tüm dosyaları macOS 27 için derler, uygulamayı ve DMG'yi paketler. İmza kimliği ve noter profili varsa imzalar ve noter onayından geçirir. Bunlar `SIGN_IDENTITY` ve `NOTARY_PROFILE` ile değiştirilebilir.

## Dil

Kaynak kod İngilizcedir. `Resources/tr.lproj/Localizable.strings`, İngilizce metinleri uygulamayla gelen tek dil olan Türkçe arayüze eşler. Yeni dil eklemek için `.lproj` klasörünü oluştur ve `build.sh` içindeki `CFBundleLocalizations` listesine ekle.

## Mimari

```
Sources/
  main.swift                 giriş noktası: arayüz ya da --mcp ile MCP sunucusu
  App/                       AppDelegate, ana menü
  Domain/                    modeller ve saf mantık: durum çözümleyici, komutlar, ayarlar, biçimlendirme
  Services/                  MQTT istemcisi, yükleme ve başlatma, dilimleme, G-code okuyucu, yapay zeka, kameralar
  ViewModels/                yazıcı, baskı işi, kamera ve konsol durumu (@MainActor)
  MCP/                       stdio MCP sunucusu, açık uygulamaya soket, araç tanımları
  */Remote/                  telefon rölesi ve yapay zeka takibi: kontrol takvimi, Gemini, röle istemcisi, ayarlar
  Views/                     SwiftUI: tasarım sistemi, sekmeler, baskı önizlemesi, kamera, konsol, menü çubuğu
relay/                       telefon için röle sunucusu (Laravel Reverb)
mobile/                      iOS ve Android telefon uygulaması (Flutter)
```

- Yazıcı az sayıda istemci kabul eder. `--mcp` süreçleri, Application Support içindeki özel bir Unix soketi üzerinden açık uygulamaya sorar; yalnızca uygulama kapalıyken kendileri bağlanır. Uygulama açılıp kapansa da oturum sürer ve uygulama açıldıktan sonra beş saniye içinde kendi bağlantısını bırakır.
- Dosyalar HTTP `PUT /upload` ile 1 MiB'lık parçalar halinde yüklenir, sonra yazıcının dosya listesiyle karşılaştırılır. Başlatma, ancak yazıcı onaylarsa ya da o dosyayı bastığını bildirirse başarılı sayılır.
- Yazıcı durumunu parça parça gönderir. Tam bir rapor gelene kadar durum bilinmiyor kalır.
- Yazıcı duraklamanın nedenini yalnızca bir kez söyler. Uygulama bunu, yeniden açılsa bile, baskı sürene kadar saklar (`JobMemory`). O anda uygulama kapalıysa neden bilinmez ve uygulama bunu söyler.
- Makara bitince yazıcı yalnızca etiketi (marka, malzeme, ad, renk) aynı olan yuvaya geçer ve etiketler yalnızca baskıdan önce değiştirilebilir. Bu yüzden **Renk fark etmesin** açıkken uygulama, baskı başlarken aynı malzemeden diğer makaralara seçilen yuvanın etiketini verir, baskıdan sonra kendi etiketlerini geri yazar (`SpareSpools`). Yedek kalmadıysa, boş yuva doldurulduktan on saniye sonra baskıyı sürdürür (`RunoutWatch`); bunun için uygulama açık olmalıdır.
- Bu Mac'ten, uygulamayla ya da MCP üzerinden yüklenen baskının dosyası Yazdır sekmesinde kendiliğinden açılır. Başka yerden başlatılan baskılarda yazıcının küçük resmi görünür.
- Uygulama her zaman koyu temadadır. Renkler, yüzeyler ve boşluklar tek yerde, `Views/DesignSystem/Theme.swift` içinde tanımlıdır; renk yalnızca durum için kullanılır.
- Hız oranları (0,5x, 1x, 1,3x, 1,6x) tahminidir. ElegooSlicer'ın kontrol sayfası bunları ilk Centauri Carbon için kullanır, Centauri Carbon 2 için oran vermez.
- Isıtmalı tabla ölçümü uygulamadan ya da MCP üzerinden başlatılamaz.
- Uygulama ve MCP sunucusu aynı `CC2Client` ve aynı `PrinterStatus` çözümleyicisini paylaşır.
- Her yazıcı komutu tipli bir `PrinterCommand`'dır; istekler yazıcının yanıtlarıyla eşleştirilir. Böylece hem arayüz hem MCP gerçek onayı ya da hatayı bildirir.
- Görünümler, gözlemlenebilir view model'ler üzerinde sade SwiftUI'dır. Yüklenme sırasında iskelet yer tutucular gösterilir; arayüz Hareketi Azalt ve VoiceOver ayarlarına uyar.
- Harici kameralar tek tek görüntü olarak okunur; netlik, kare hızından önce gelir: her zaman ana akış, Hikvision'da kameranın listelediği en büyük boyut, varsayılan olarak 2 saniyede bir. Büyütülen kamera, kıstırma hareketi ya da büyüteç düğmeleriyle 8 kata kadar yakınlaştırılabilir.
- ElegooSlicer aynı anda tek iş çalıştırır, çünkü yan yana çalışan kopyalar birbirinin ayarlarını karıştırır.
- Kamera erişimi `curl` ve isteğe bağlı olarak `ffmpeg` kullanır: `curl`, üçüncü taraf bağımlılık olmadan digest kimlik doğrulaması ve arabelleksiz MJPEG akışı sağlar.
