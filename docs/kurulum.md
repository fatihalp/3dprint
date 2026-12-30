[← README](../README.md)

# Yazıcı ve kamera kurulumu

- **Yazıcı:** Üstteki Wi-Fi düğmesine tıkla; yazıcının IP adresini, seri numarasını ve LAN erişim kodunu gir (yazıcıda `Settings → Network → LAN Only Mode`). Hiçbir alan önceden dolu gelmez. Yazıcının IP adresi sonradan değişirse uygulama ve MCP sunucusu onu seri numarasından yeniden bulur (52700 portunda UDP yayını), yeni adresi kaydeder ve bağlanır. Yazıcı, Mac ile aynı alt ağda olmalıdır.
- **Kamera:** Bağlanan her kamera, kamera duvarında görünür. Büyütmek için çift tıkla (Esc geri döner), boyutu − / + ile değiştir, yer değiştirmek için sürükle ya da kamerayı menüsünden gizle; düzen hatırlanır. Yazıcının kendi kamerası ek ayar istemez. Harici Hikvision, Dahua veya özel RTSP kameraları için kamera çubuğundan kamera yöneticisini aç. Kamera parolaları macOS Anahtar Zinciri'nde de saklanabilir:
  ```bash
  security add-generic-password -U -s filament-camera -a admin -w
  ```
- **Ortam değişkenleri:** `PRINTER_IP`, `PRINTER_SN`, `PRINTER_ACCESS_CODE` ve `CAMERA_PASSWORD`, kayıtlı ayarların önüne geçer.
