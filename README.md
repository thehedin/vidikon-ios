<p align="center">
  <img src="Vidikon/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png" width="96" alt="Видикон">
</p>

<h1 align="center">Видикон — личный кабинет для iPhone</h1>

<p align="center">
  <img alt="iOS 16+" src="https://img.shields.io/badge/iOS-16%2B-007AFF?logo=apple&logoColor=white">
  <img alt="SwiftUI" src="https://img.shields.io/badge/SwiftUI-5.9-FA7343?logo=swift&logoColor=white">
  <img alt="XcodeGen" src="https://img.shields.io/badge/project-XcodeGen-0AAF4D">
</p>

Мобильный личный кабинет абонента интернет-провайдера «Видикон».
Нативное приложение на SwiftUI: баланс и платежи всегда под рукой,
управление тарифом и услугами, своевременные уведомления о важных событиях.

## Скриншоты

<p align="center">
  <img src="screenshots/iphone18promax/01-welcome.png" width="180" alt="Экран приветствия">
  <img src="screenshots/iphone18promax/04-login.png" width="180" alt="Вход в кабинет">
  <img src="screenshots/iphone18promax/06-balance.png" width="180" alt="Баланс">
</p>
<p align="center">
  <img src="screenshots/iphone18promax/07-payments.png" width="180" alt="Платежи">
  <img src="screenshots/iphone18promax/08-payment-history.png" width="180" alt="История платежей">
  <img src="screenshots/iphone18promax/09-services.png" width="180" alt="Тарифы и услуги">
</p>
<p align="center">
  <img src="screenshots/iphone18promax/10-news.png" width="180" alt="Новости">
  <img src="screenshots/iphone18promax/11-help.png" width="180" alt="Помощь">
  <img src="screenshots/iphone18promax/12-pin.png" width="180" alt="PIN-код">
</p>

## Возможности

**Личный кабинет**

- **Баланс** — текущий баланс, обещанный платёж, карусель подсказок.
- **Платежи** — пополнение счёта и история платежей с фильтром по периоду.
- **Тарифы и услуги** — текущий тариф, смена тарифного плана, актуальный
  каталог тарифов, добровольная блокировка.

**Подключение**

- **Стать клиентом** — заявка на подключение прямо из приложения.
- **Проверка адреса** — возможность подключения по выбранной улице и дому.

**Новости и уведомления**

- Лента новостей провайдера.
- Уведомления о новостях, новых платежах и необходимости пополнить счёт.
- Периодическая фоновая проверка без участия пользователя; каждую категорию
  уведомлений можно отключить в настройках.

**Несколько абонентов**

- Переключение между сохранёнными профилями, сохранённый баланс с датой
  снимка.

**Безопасность**

- Вход по номеру договора и паролю; защита экрана PIN-кодом и Face ID.
- Пароли хранятся в Keychain, cookie и CSRF-токены — только в памяти.
- Полное удаление данных при выходе из аккаунта.

**Оформление**

- Фирменная палитра, плавные переходы между экранами, экран приветствия
  при первом запуске и приветствие по имени после входа.

## Требования

- iPhone с iOS 16 или новее (портретная ориентация).
- Для сборки: macOS, Xcode 15+, [XcodeGen](https://github.com/yonaskolb/XcodeGen).

## Установка тестовой сборки

Готовый неподписанный `.ipa` всегда лежит в свежем релизе:

**https://github.com/thehedin/vidikon-ios/releases/latest**

Установка на iPhone — через Sideloadly или AltStore, пошагово описано в
[`INSTALL.md`](INSTALL.md).

## Сборка и тесты

```sh
xcodegen generate
xcodebuild build \
  -project Vidikon.xcodeproj -scheme Vidikon \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO
xcodebuild test \
  -project Vidikon.xcodeproj -scheme Vidikon \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  CODE_SIGNING_ALLOWED=NO
```

CI — [Codemagic](https://codemagic.io): [`codemagic.yaml`](codemagic.yaml)
прогоняет тесты на симуляторе, собирает неподписанный `.ipa` и публикует его
в релиз версии (`vX.Y.Z`). Запускается на каждый пуш в `main`.

## Структура

```
Vidikon/
  App/        точка входа, роутер уведомлений
  Core/       сеть, сессия, парсинг HTML, модели, хранилище
  UI/         экраны кабинета, стартовые экраны, замок PIN/Face ID
  Resources/  иконка, Info.plist
VidikonTests/ модульные тесты (XCTest)
```

## Зависимости

Единственная внешняя зависимость — [SwiftSoup](https://github.com/scinfu/SwiftSoup)
(разбор HTML кабинета). Без аналитики и пуш-уведомлений: уведомления
формируются локально на устройстве.

