# Видикон — личный кабинет для iPhone

Нативная версия личного кабинета интернет-провайдера «Видикон» на SwiftUI.
Порт Android-приложения: те же экраны, тексты и бизнес-правила, но с Face ID
вместо отпечатка пальца.

> Неофициальный клиент. Проект не связан с провайдером; права на товарные знаки
> принадлежат правообладателю.

## Возможности

- **Баланс** — текущий баланс, обещанный платёж, карусель подсказок.
- **Платежи** — оплата, история платежей с фильтром по периоду.
- **Тарифы и услуги** — текущий тариф, смена тарифного плана, подбор тарифа,
  добровольная блокировка.
- **Новости** — лента новостей провайдера.
- **Помощь** — форма обращения в поддержку (WebView).
- **Несколько абонентов** — переключение между сохранёнными профилями,
  сохранённый баланс с датой снимка.
- **Защита входа** — PIN-код и Face ID, пароли в Keychain, cookie и CSRF —
  только в памяти.

## Требования

- iPhone с iOS 16 или новее (портретная ориентация).
- Для сборки: macOS, Xcode 15+, [XcodeGen](https://github.com/yonaskolb/XcodeGen).

## Установка тестовой сборки

Готовый неподписанный `.ipa` всегда лежит в свежем релизе:

**https://github.com/thehedin/vidikon-ios/releases/tag/latest**

Установка на iPhone — через Sideloadly или AltStore, пошагово описано в
[`dist/Инструкция-проверка.txt`](dist/Инструкция-проверка.txt).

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
в релиз `latest`. Запускается на каждый пуш в `main`.

## Структура

```
Vidikon/
  App/        точка входа, роутер уведомлений
  Core/       сеть, сессия, парсинг HTML, модели, хранилище
  UI/         экраны кабинета, замок PIN/Face ID
  Resources/  иконка, Info.plist
VidikonTests/ модульные тесты (XCTest)
dist/         инструкция по установке тестовой сборки
```

## Зависимости

Единственная внешняя зависимость — [SwiftSoup](https://github.com/scinfu/SwiftSoup)
(разбор HTML кабинета). Без аналитики, push-уведомлений и тёмной темы — как в
Android-версии.
