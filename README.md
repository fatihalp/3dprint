# 3D Print

Elegoo Centauri Carbon 2'yi yerel ağdan izleyen ve yöneten, macOS'e özel bir uygulama. Modelleri ElegooSlicer'ı açmadan önizler, dilimler ve yazdırır; canlı kameraları gösterir, baskıyı yapay zekayla takip eder ve iOS ya da Android telefondan izlenebilir. Menü çubuğu bileşeni ve yapay zeka asistanları için yerleşik bir MCP sunucusu da vardır.

**[macOS için indir (DMG)](https://github.com/fatihalp/3dprint/releases/latest/download/3D-Print.dmg)** · [Tüm sürümler](https://github.com/fatihalp/3dprint/releases)

![Baskı sırasında 3D Print: canlı kamera, ilerleme, sıcaklıklar, fanlar ve filament yuvaları](assets/screenshot.png)

## Özellikler

Ekran görüntüleri gerçek bir baskı sırasında alındı.

### Baskıyı başlamadan gör

Bir model ya da G-code dosyası yükle, uygulamanın önerdiği ayarlarla dilimle ve katman katman incele. Duvar, dolgu, destek ve kenarlık ayrı renktedir ve gizlenebilir. Süre, filament ağırlığı ve katman sayısı, yazıcıya bir şey gönderilmeden önce görünür.

![Yazdır sekmesi: renkli duvar, dolgu ve kenarlıkla katman önizlemesi, baskı süresi ve filament ağırlığı](assets/screenshot-print.png)

### Filament ve kontrol

<table>
  <tr>
    <th width="50%">Yedek makara</th>
    <th width="50%">Tam kontrol</th>
  </tr>
  <tr>
    <td valign="top">Makara bitince baskı, aynı malzemenin olduğu başka bir yuvadan sürer; istersen rengine de bakılmaz. Yedek yoksa boş yuvaya makara takılınca kendisi devam eder.</td>
    <td valign="top">Hız, nozul ve tabla sıcaklığı, ışık, hareket ve kalibrasyon. Süren baskıyı bozabilecek işlemler baskı boyunca kilitlidir.</td>
  </tr>
  <tr>
    <td><img src="assets/screenshot-filament.png" alt="Filament sekmesi: dört CANVAS yuvası ve yedek makara anahtarları"></td>
    <td><img src="assets/screenshot-control.png" alt="Kontrol sekmesi: hız, sıcaklıklar, ışık, hareket ve kalibrasyon"></td>
  </tr>
</table>

### Telefon ve yapay zeka takibi

Baskıyı kendi röle sunucun üzerinden telefonundan izle, hatalı baskıyı kameradan Gemini arasın. Yalnızca haber verir, baskıyı hiç durdurmaz. Kurulum için: [Telefon ve yapay zeka takibini kurma](#telefon-ve-yapay-zeka-takibini-kurma).

<img src="assets/screenshot-watch.png" width="520" alt="Telefon rölesi ve Gemini takibi ayarları">

### Ve dahası

- **Kamera duvarı:** yazıcının kamerası ile Hikvision, Dahua ve RTSP kameraları yan yana
- **Test baskısı:** tek tıkla küçük bir parça basıp yazıcıyı dener
- **Menü çubuğu:** pencereyi açmadan ilerlemeyi gösterir
- **MCP sunucusu:** yapay zeka asistanları baskı hazırlayabilir, denetleyebilir ve izleyebilir

## Gereksinimler

- macOS 27 veya üstü
- Dilimleme için ElegooSlicer
- Kaynaktan derlemek için Xcode Command Line Tools (`swiftc`, Swift 6)
- Üçüncü taraf paket gerekmez: uygulama yalnızca sistem kütüphanelerini kullanır (SwiftUI, AppKit, Network, CryptoKit, ImageIO)

## İndirme

1. [**3D-Print.dmg**](https://github.com/fatihalp/3dprint/releases/latest/download/3D-Print.dmg) dosyasını indir (en son sürüm, imzalı ve Apple noter onaylı, Apple silicon).
2. Aç ve **3D Print.app** uygulamasını **Uygulamalar** klasörüne sürükle.

Sürüm notları ve eski sürümler [Releases](https://github.com/fatihalp/3dprint/releases) sayfasındadır.

## Kaynaktan derleme

```bash
bash build.sh
open "build/3D Print.app"
```

`build.sh`, `Sources/` altındaki tüm dosyaları macOS 27 için derler, uygulamayı ve DMG'yi paketler. İmza kimliği ve noter profili varsa imzalar ve noter onayından geçirir. Bunlar `SIGN_IDENTITY` ve `NOTARY_PROFILE` ile değiştirilebilir.

## Kurulum

- **Yazıcı:** Üstteki Wi-Fi düğmesine tıkla; yazıcının IP adresini, seri numarasını ve LAN erişim kodunu gir (yazıcıda `Settings → Network → LAN Only Mode`). Hiçbir alan önceden dolu gelmez. Yazıcının IP adresi sonradan değişirse uygulama ve MCP sunucusu onu seri numarasından yeniden bulur (52700 portunda UDP yayını), yeni adresi kaydeder ve bağlanır. Yazıcı, Mac ile aynı alt ağda olmalıdır.
- **Kamera:** Bağlanan her kamera, kamera duvarında görünür. Büyütmek için çift tıkla (Esc geri döner), boyutu − / + ile değiştir, yer değiştirmek için sürükle ya da kamerayı menüsünden gizle; düzen hatırlanır. Yazıcının kendi kamerası ek ayar istemez. Harici Hikvision, Dahua veya özel RTSP kameraları için kamera çubuğundan kamera yöneticisini aç. Kamera parolaları macOS Anahtar Zinciri'nde de saklanabilir:
  ```bash
  security add-generic-password -U -s filament-camera -a admin -w
  ```
- **Ortam değişkenleri:** `PRINTER_IP`, `PRINTER_SN`, `PRINTER_ACCESS_CODE` ve `CAMERA_PASSWORD`, kayıtlı ayarların önüne geçer.

## Model yazdırma

**Yazdır** sekmesi `.stl`, `.obj`, `.3mf` (tek nesne) veya `.gcode` dosyası alır:

1. Model tablanın üzerinde görünür. Sağ ön köşe (X 246–256, Y 0–20) boş bırakılır.
2. Uygulama; ElegooSlicer profillerine, parçanın şekline, seçilen yuvadaki filamente ve amaca (hızlı taslak, normal, sağlam) göre ayar önerir ve nedenini kısaca yazar.
3. **Dilimle**, ElegooSlicer'ın komut satırını arka planda çalıştırır; bu yüzden ElegooSlicer kurulu olmalıdır. Ardından katmanlar, süre, ağırlık ve destekler gösterilir. **Tabla** satırı tablayı gizler, **Alttan** alt yüzü ve ilk katmanı gösterir.
4. G-code gönderilmeden önce tabla türü, ayrılmış köşe ve malzeme açısından denetlenir. **Yazdır** onay ister, dosyayı yükler ve baskıyı başlatır.

### Test baskısı

Durum sekmesindeki **Test baskısı**, yazıcıyı tek tıkla ve onay sormadan dener; bu yüzden tabla boş olmalıdır. Uygulama, düğmenin üstünde seçilen CANVAS yuvası için (başka yuva seçilmezse etkin olan) küçük bir parça dilimler: taban, iki kule, 45° çıkıntı ve köprü; PLA ile yaklaşık 15 dakika. Işığı açar, kamerayı büyütür, dosyayı yükler ve baskıyı başlatır. Başlatma komutu gönderilene kadar iptal edilebilir. Baskı sürerken kart, her adımda neye bakılacağını söyler ve o anın kamera görüntüsünü saklar. Baskıyı uygulama değil, sen değerlendirirsin. Görüntüler kart kapatılana ya da uygulamadan çıkılana kadar durur.

Baskı için ısıtmalı tabla ölçümü hiç çalışmaz: seçenek kapalı kalır ve her `BED_MESH_CALIBRATE` satırı yorum satırına çevrilir.

**Yapay zeka ile iyileştir**, varsa Apple'ın cihaz üzerindeki modelini kullanır. Yoksa kurulu `claude` komutunu kendi oturumuyla kullanır ve önce Mac'ten hangi verinin çıkacağını gösterir: ölçüler ve ayarlar, model dosyası asla. Yanıtlar yalnızca listelenen ayarları güvenli sınırlar içinde değiştirebilir, gerisi yok sayılır. Yapay zeka olmadan da kurallar çalışır. Bu özellik API anahtarı istemez.

## Telefon ve yapay zeka takibini kurma

… menüsünden **Telefon ve yapay zeka takibi**'ni aç. Mac açık, yazıcının ağında ve uygulama çalışır durumda kalmalıdır; baskı sırasında Mac uykuya geçmez.

- **Telefon:** [`mobile/`](mobile/README.md) içindeki iOS ve Android uygulaması kamerayı, üzerinde yazıcının durumu ve yapay zekanın sonucuyla birlikte gösterir; ilerleme, sıcaklıklar ve uyarılar da görünür. [`relay/`](relay/README.md) içindeki kendi röle sunucun (Laravel Reverb) sayesinde sabit IP olmadan her yerden çalışır. Sunucunun adresini ve kurulum anahtarını bir kez gir, sonra QR kodu telefonla okut. Kamera görüntüsü yalnızca bir telefon izlerken yüklenir, saniyede yaklaşık 3 kare. Telefon yalnızca izler. Anlık bildirim yoktur: durum, telefon uygulaması açıkken görünür.
- **Yapay zeka takibi:** Gemini API anahtarı girilince hatalı baskıyı Gemini arar; telefon uygulaması gerekmez:
  - yazıcı ısınırken, eksenleri sıfırlarken ya da duraklatılmışken bakılmaz;
  - ilk 15 dakikada ve ilk 3 katman daha uzun sürerse o süre boyunca (en fazla 45 dakika) 2 dakikada bir bakılır;
  - sonra her şey yolundaysa 5, 10, 20 ve en fazla 30 dakikada bir; 10 saatte yaklaşık 30 kontrol;
  - şüphe bir dakika sonra yeniden kontrol edilir ve ancak ikinci görüntü de gösterirse sorun sayılır;
  - hatalar ve karanlık görüntüler kontrolleri sıklaştırmaz, seyrekleştirir.

  Yalnızca haber verir; baskıyı asla duraklatmaz veya durdurmaz. Her kontrolde Google'a bir görüntü ve ilerleme bilgisi gönderilir. Anahtar macOS Anahtar Zinciri'nde saklanır.
- İkisi için de tek kamera kullanılır; başka biri seçilmezse yazıcının kendi kamerası. Diğer kameraların görüntüleri gönderilmez.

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

## MCP sunucusu

Uygulamada stdio üzerinden çalışan bir [Model Context Protocol](https://modelcontextprotocol.io) sunucusu vardır. Aşağıdaki yapılandırmayı … menüsündeki **MCP ayarı** penceresinden kopyala ya da Claude Desktop, Cursor veya başka bir MCP istemcisine elle ekle:

```json
{
  "mcpServers": {
    "3dprint": {
      "command": "/Applications/3D Print.app/Contents/MacOS/3D Print",
      "args": ["--mcp"]
    }
  }
}
```

Araçlar uygulamanın yaptığı her şeyi kapsar. Mac'teki yavaş işler (dilimleme, önizleme, denetim) durdurma komutunu bekletmez.

Kontrol araçları yazıcının yanıtını bekler, onayını ya da hatasını bildirir. Yazıcı zamanında yanıt vermezse sonuç bunu söyler ve `get_printer_status` ile doğrulamayı önerir.

### Araçlar

| Araç | Ne yapar |
| --- | --- |
| `get_printer_status` | Canlı durum, baskı ilerlemesi, katmanlar, sıcaklıklar, fanlar, konum, CANVAS yuvaları, depolama ve uyarılar. Yazıcı hata kodlarını yalnızca bir kez bildirdiği için `recent_alerts` onları zamanlarıyla saklar; `slot_warning` başka bir makara kullanıldığında haber verir. Bilinmeyen değerler `null` olur. |
| `capture_camera_image` | Yazıcının kamerasından (`source: "cc2"`) ya da tanımlı harici bir kameradan (`source: "external"`, isteğe bağlı `camera_name`) JPEG görüntü; isteğe bağlı `save_path`. |
| `upload_and_print_gcode` | Bir `.gcode` dosyasını LAN üzerinden yükler, istenirse başlatır (`slot` 0–3, `start_immediately`). Dosya ile yuvanın malzemesi farklıysa, `allow_material_mismatch` verilmedikçe reddeder. |
| `prepare_print` | Modeli (`.stl`, `.obj`, `.3mf`) inceler, `goal` ve `slot` için ayar önerir, Mac'te dilimler ve G-code'u denetler. `turns`, izin verilen aralıklarda `settings` ve `use_ai` alır. Yazıcıya bir şey göndermez. |
| `render_print_preview` | Tabladaki modelin ya da bir `.gcode` dosyasının belirli bir `layer`'a kadar resmi; önden, arkadan, soldan, sağdan, üstten veya alttan. Alttan bakışta tabla gizlenir. |
| `check_gcode` | Bir `.gcode` dosyasının süresi, ağırlığı, sıcaklıkları, tabla yüzü, tabla ölçümü ve sorunları; bir `slot` ile uyuşup uyuşmadığı. |
| `show_in_app` | Açık pencerede bir dosya, katman ya da sekme gösterir, çizgi renklerini veya tablayı gizler ya da pencerede ne göründüğünü bildirir. |
| `control_print_job` | `pause`, `resume`, `stop` veya `emergency_stop`. |
| `set_printer_controls` | Nozul ve tabla hedefleri, hız modu, ışık ve fan hızları. |
| `move_printer_axes` | Eksenleri sıfırlar (`home`) ya da X/Y/Z'yi milimetre cinsinden hareket ettirir (`move`). |
| `manage_canvas_filament` | CANVAS birimi için `refresh`, `load`, `unload`, `edit` veya `auto_refill`. |
| `manage_printer_files` | Yazıcıdaki dosyalar için `list`, `thumbnail`, `start` veya `delete`. |
| `run_printer_calibration` | `vibration`, `pid` veya `self_check`. Isıtmalı tabla ölçümü reddedilir. |
| `configure_printer_connection` | Yazıcının IP adresini, seri numarasını veya erişim kodunu değiştirip kaydeder ya da bağlantıyı keser (`disconnect`). |
| `manage_cameras` | Kameraları listeler, ekler, değiştirir, siler, gizler, düzenler, duraklatır veya yeniden bağlar. `list` dışında uygulamanın açık olması gerekir. Parolalar yalnızca uygulamada girilir. |
| `get_printer_log` | Mac ile yazıcı arasındaki son mesajlar. |
| `send_raw_printer_command` | Yazıcıya numarasıyla bir metot gönderir. Baskı başlatma ve tabla ölçümü reddedilir. |
