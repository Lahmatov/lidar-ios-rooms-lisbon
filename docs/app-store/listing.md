# Store listing drafts

Drafts for App Store Connect. Limits are checked by `python3 scripts/check_store_listing.py`.
No third-party brand names in the name, subtitle or keywords (guidelines 4.1(c), 2.3.7); the description avoids them too.
No accuracy claims (2.3.1, 2.3.7).

## English (primary)

<!-- field: name -->
ScanSpace
<!-- end -->

<!-- field: subtitle -->
LiDAR room & furniture planner
<!-- end -->

<!-- field: promotional -->
Scan a room with LiDAR, get a floor plan, and try furniture layouts in 2D and 3D. Your scans stay on your iPhone.
<!-- end -->

<!-- field: keywords -->
lidar,room scanner,floor plan,furniture,layout,3d scan,interior,planner,renovation,measure,home
<!-- end -->

<!-- field: description -->
ScanSpace turns your iPhone's LiDAR scanner into a room and furniture planner.

SCAN
• Scan rooms into a floor plan with walls, doors and windows.
• Scan several rooms and join them into one plan.
• Scan single objects, such as your own furniture, into 3D models.

PLAN
• Place furniture on the plan in 2D and look at the result in 3D.
• Drag, rotate and snap pieces to walls and to each other.
• See right away when a piece blocks a door, a window or a walkway.
• Keep several layouts per room and compare them.

SEE IT IN YOUR ROOM
• Try a piece of furniture on your floor in AR.
• Line up a saved plan with the room and see the whole layout.

CATALOG
• Build your own furniture catalog with sizes, colours and 3D models (USDZ, GLB).
• Use your scanned furniture next to catalog items.

BACKUP
• Save everything, or a single scan, to one file in a place you choose, and import it later.

OPTIONAL AI ASSISTANT
• Describe what you want in plain words and get a layout proposal.
• Every proposal is checked against clearance rules before you see it, and nothing changes until you accept it.
• The assistant is optional. It needs your own API key for a third-party AI service and sends the floor plan, your furniture list and your request to that service only after you agree. Everything else works without it.

PRIVATE BY DESIGN
• No account, no ads, no analytics.
• Scans, plans and layouts are stored on your device and are visible in the Files app.

GOOD TO KNOW
• Requires an iPhone with a LiDAR scanner (Pro models).
• Measurements come from the device's sensors and are approximate. Check important dimensions with a tape measure before you buy or build.
<!-- end -->

## Русский

<!-- field: name -->
ScanSpace
<!-- end -->

<!-- field: subtitle -->
Скан комнат и расстановка
<!-- end -->

<!-- field: promotional -->
Отсканируйте комнату лидаром, получите план и примерьте расстановку мебели в 2D и 3D. Сканы остаются на вашем iPhone.
<!-- end -->

<!-- field: keywords -->
лидар,сканер,план,мебель,ремонт,интерьер,3d
<!-- end -->

<!-- field: description -->
ScanSpace превращает лидар вашего iPhone в планировщик комнат и мебели.

СКАНИРОВАНИЕ
• Сканируйте комнаты и получайте план со стенами, дверями и окнами.
• Сканируйте несколько комнат и объединяйте их в один план.
• Сканируйте отдельные предметы, например свою мебель, в 3D‑модели.

ПЛАНИРОВАНИЕ
• Расставляйте мебель на плане в 2D и смотрите результат в 3D.
• Двигайте и поворачивайте предметы, они прилипают к стенам и друг к другу.
• Сразу видно, если предмет загораживает дверь, окно или проход.
• Храните несколько расстановок для комнаты и сравнивайте их.

В ВАШЕЙ КОМНАТЕ
• Примерьте предмет мебели на своём полу в дополненной реальности.
• Совместите сохранённый план с комнатой и увидьте всю расстановку.

КАТАЛОГ
• Ведите свой каталог мебели с размерами, цветами и 3D‑моделями (USDZ, GLB).
• Используйте отсканированную мебель вместе с каталогом.

РЕЗЕРВНАЯ КОПИЯ
• Сохраните всё или один скан в файл в выбранном месте и импортируйте его позже.

НЕОБЯЗАТЕЛЬНЫЙ ИИ‑АССИСТЕНТ
• Опишите словами, что вам нужно, и получите вариант расстановки.
• Каждый вариант проверяется по правилам проходов до показа, и ничего не меняется без вашего подтверждения.
• Ассистент необязателен. Ему нужен ваш собственный API‑ключ стороннего ИИ‑сервиса; план, список мебели и ваш запрос отправляются в этот сервис только после вашего согласия. Всё остальное работает без него.

ПРИВАТНОСТЬ
• Без аккаунта, рекламы и аналитики.
• Сканы, планы и расстановки хранятся на устройстве и видны в приложении «Файлы».

ВАЖНО
• Нужен iPhone с лидаром (модели Pro).
• Размеры получены с датчиков устройства и приблизительны. Перед покупкой или ремонтом проверьте важные размеры рулеткой.
<!-- end -->

## Screenshot plan

Mandatory today: iPhone with Dynamic Island, medium display, 1179 x 2556 or 1206 x 2622 portrait, 1 to 10 images, PNG or
JPEG without alpha. Add a large-display set (1290 x 2796 or 1320 x 2868) to be safe; the specification is ambiguous about
when the large set is required. From April 2027, apps built with the iOS 27.1 SDK also need iPhone Duo screenshots.

Take them on a device from the Release scheme, with your own demo room, and with no third-party product names visible.

1. Room scan in progress (camera with the capture overlay).
2. Floor plan in 2D with dimensions and furniture.
3. The same room in 3D.
4. Layout editor: dragging a piece with a clearance warning.
5. Furniture catalog.
6. Assistant proposal preview with the list of checks (use custom catalog items in the picture).
7. Object scan viewer.
