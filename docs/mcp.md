[← README](../README.md)

# MCP sunucusu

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

## Araçlar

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
