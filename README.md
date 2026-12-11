<div align="center">

# 🏝️ Powerdrill Island

**«Динамический остров» для рабочего стола Windows: кредиты, задачи и контекст Powerdrill Desktop в реальном времени**

![PowerShell](https://img.shields.io/badge/PowerShell-5.1+-5391FE?logo=powershell&logoColor=white)
![Node.js](https://img.shields.io/badge/Node.js-22.5+-339933?logo=node.js&logoColor=white)
![WPF](https://img.shields.io/badge/UI-WPF-512BD4?logo=dotnet&logoColor=white)
![Windows](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D6?logo=windows&logoColor=white)
![License](https://img.shields.io/badge/license-MIT-green)

</div>

---

Небольшая «пилюля» по центру верхнего края экрана. При наведении она раскрывается в панель со статистикой, а во время работы агента пульсирует.

## ✨ Возможности

- 💳 **Дневной и месячный лимит кредитов**: остаток, процент, время до сброса
- 🔥 **Скорость расхода**: кредиты в час, токены в минуту, прогноз, хватит ли до сброса
- 🧩 **Заполненность контекста** текущей сессии
- ⚙️ **Активные задачи** и их текущие действия
- 📊 **История расхода** за 7 дней и последние сессии
- ⌨️ Горячая клавиша `Ctrl + Alt + I`, закрепление панели, иконка в трее
- 🎬 Плавная анимация, автоскрытие в полноэкранных приложениях, автозапуск

## 📸 Скриншоты

<table>
  <tr>
    <td align="center" valign="top" rowspan="2"><img src="docs/panel.png" width="340" alt="Раскрытая панель"/><br/><sub>Раскрытая панель (наведение или <code>Ctrl + Alt + I</code>)</sub></td>
    <td align="center" valign="top"><img src="docs/pill.png" width="300" alt="Свёрнутый остров"/><br/><sub>В покое: остаток кредитов</sub></td>
  </tr>
  <tr>
    <td align="center" valign="top"><img src="docs/live.png" width="300" alt="Агент работает"/><br/><sub>Агент работает: пульсирующая точка</sub></td>
  </tr>
</table>

> На скриншотах демонстрационные данные.

## 🚀 Запуск

Требуется **Node.js 22.5+** (используется встроенный `node:sqlite`) и Windows PowerShell.

```powershell
git clone https://github.com/Proviser/powerdrill-island.git
cd powerdrill-island
.\start-widget.vbs
```

Как это работает: `collector.mjs` читает локальную базу Powerdrill (`~/.local/share/powerdrill/opencode.db`, папку с базой можно переопределить переменной `POWERDRILL_DB`) и пишет `status.json`. `widget.ps1` отрисовывает остров на WPF.

## ⚙️ Настройки — `config.json`

| Ключ | По умолчанию | Описание |
|---|---|---|
| `dailyCredits` | `1000` | Дневной лимит кредитов |
| `monthlyCredits` | `0` | Месячный лимит (0 — не показывать) |
| `contextLimit` | `200000` | Размер окна контекста |
| `refreshSeconds` | `1` | Частота обновления |
| `burnWindowMinutes` | `30` | Окно для расчёта скорости расхода |
| `maxTasks` | `6` | Сколько задач показывать |
| `lowCreditsPct` | `15` | Порог предупреждения |
| `hotkey` | `Ctrl+Alt+I` | Горячая клавиша |
| `hoverDelayMs` | `120` | Задержка раскрытия при наведении, мс |
| `collapseDelayMs` | `450` | Задержка сворачивания, мс |
| `hideInFullscreen` | `true` | Прятать в полноэкранных приложениях |

## 🗂 Структура

```
powerdrill-island/
├── widget.ps1        # главный цикл, анимация, режимы
├── collector.mjs     # сборщик статистики из БД
├── config.json       # настройки
├── start-widget.vbs  # тихий запуск без консоли
├── docs/             # скриншоты
└── lib/
    ├── native.ps1    # WinAPI: горячие клавиши, полноэкранный режим
    ├── shell.ps1     # трей, автозапуск, конфиг, коллектор
    └── ui.ps1        # разметка и отрисовка панели
```

## 📄 Лицензия

[MIT](LICENSE)
