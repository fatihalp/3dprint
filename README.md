# 3D Print

Elegoo Centauri Carbon 2'yi yerel ağdan izleyen ve yöneten macOS uygulaması. Modelleri önizler, dilimler ve yazdırır; canlı kameraları gösterir.

<a href="https://github.com/fatihalp/3dprint/releases/latest/download/3D-Print.dmg"><img src="assets/download-button.svg" height="52" alt="macOS için indir (DMG)"></a>

[Tüm sürümler](https://github.com/fatihalp/3dprint/releases)

![Baskı sırasında 3D Print: canlı kamera, ilerleme, sıcaklıklar, fanlar ve filament yuvaları](assets/screenshot.png)

## Özellikler

- **Kamera duvarı:** yazıcının kamerası ile Hikvision, Dahua ve RTSP kameraları yan yana
- **Test baskısı:** tek tıkla küçük bir parça basar; onay sormaz, tabla boş olmalıdır
- **Menü çubuğu:** pencereyi açmadan ilerlemeyi gösterir
- **MCP sunucusu:** yapay zeka asistanları baskı hazırlayabilir, denetleyebilir ve izleyebilir

### Önizle, dilimle, yazdır

`.stl`, `.obj`, `.3mf` veya `.gcode` dosyasını aç, önerilen ayarlarla dilimle, katmanları incele ve yazdır. Ayrıntılar: [Model yazdırma](docs/yazdirma.md).

![Yazdır sekmesi: katman önizlemesi, baskı süresi ve filament ağırlığı](assets/screenshot-print.png)

### Filament ve kontrol

Makara bitince baskı aynı malzemeden başka bir yuvadan sürer. Hız, sıcaklık, ışık ve hareket tek yerden yönetilir.

<img src="assets/screenshot-filament.png" width="49%" alt="Filament sekmesi: CANVAS yuvaları ve yedek makara anahtarları"> <img src="assets/screenshot-control.png" width="49%" alt="Kontrol sekmesi: hız, sıcaklıklar, ışık ve hareket">

### Telefon ve yapay zeka takibi

Baskıyı telefonundan izle, hatalı baskıyı kameradan Gemini arasın. Yalnızca haber verir, baskıyı durdurmaz. Her kontrolde Google'a bir kamera görüntüsü gönderilir.

<img src="assets/screenshot-watch.png" width="520" alt="Telefon rölesi ve Gemini takibi ayarları">

Telefon için kendi röle sunucun gerekir: [`relay/`](relay/README.md). Telefon uygulaması: [`mobile/`](mobile/README.md). Mac açık, uygulama çalışır durumda kalmalıdır. Kurulum ve kontrol sıklığı: [Telefon ve yapay zeka takibi](docs/telefon-ve-yapay-zeka.md).

## Kurulum

macOS 27 ve Apple silicon gerekir. Dilimleme için ElegooSlicer kurulu olmalıdır.

1. [**3D-Print.dmg**](https://github.com/fatihalp/3dprint/releases/latest/download/3D-Print.dmg) dosyasını indir, **3D Print.app** uygulamasını **Uygulamalar**'a sürükle.
2. Yazıcıda `Settings → Network → LAN Only Mode` ekranını aç.
3. Uygulamada Wi-Fi düğmesine tıkla; yazıcının IP adresini, seri numarasını ve erişim kodunu gir. Mac ile yazıcı aynı ağda olmalıdır.

Harici kameralar, parolalar ve ortam değişkenleri: [Yazıcı ve kamera kurulumu](docs/kurulum.md).

## MCP

Yapılandırmayı … menüsündeki **MCP ayarı** penceresinden kopyala ya da istemcine elle ekle:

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

Tüm araçların listesi: [MCP sunucusu](docs/mcp.md).

## Geliştirme

Swift 6 ve Xcode Command Line Tools yeterlidir, üçüncü taraf paket yoktur.

```bash
bash build.sh
open "build/3D Print.app"
```

İmzalama, dil ekleme ve mimari: [Geliştirme](docs/gelistirme.md).
