# Lucid

macOS menu bar app для предотвращения сна системы.

## Архитектура

```
LucidApp (@main)
└── AppDelegate
    ├── StatusItem (menu bar icon)
    ├── PopoverPanel (UI)
    └── SleepManager
        ├── HelperClient (XPC → com.lucid.helper)
        ├── PowerMonitor (IOKit, poll 10s)
        ├── DisplayMonitor (CoreGraphics, poll 2s)
        └── LidMonitor (IOKit, poll 1s)
```

## Privileged Helper

Helper (`com.lucid.helper`) запускается как LaunchDaemon с root-правами для выполнения `pmset -a disablesleep`.

**Расположение:**
- `/Library/PrivilegedHelperTools/com.lucid.helper`
- `/Library/LaunchDaemons/com.lucid.helper.plist`

**Безопасность:**
- XPC проверяет подпись клиента (bundle ID + Team ID)
- Team ID извлекается из подписи helper динамически
- В debug-сборке проверка отключена

## Сборка

```bash
./build.sh          # release
./build.sh --debug  # debug (без проверки подписи)
```

## Ключевые файлы

| Файл | Описание |
|------|----------|
| `Sources/Lucid/Services/SleepManager.swift` | Основная логика |
| `Sources/Lucid/Services/HelperClient.swift` | XPC клиент |
| `Sources/LucidHelper/main.swift` | Helper entry point + верификация |
| `Sources/LucidHelper/HelperTool.swift` | Реализация pmset команд |
| `Resources/install-helper.sh` | Установка helper |

## Поведение

- **Левый клик** → popover
- **Правый клик** → toggle sleep prevention
- **Ctrl+клик** → popover с advanced options

### Таблица состояний

| Питание | Монитор | Крышка  | Поведение                 |
|---------|---------|---------|---------------------------|
| ✅/❌   | ✅      | Закрыта | Не спать, монитор работает |
| ✅/❌   | ✅      | Открыта | Не спать, оба экрана      |
| ✅/❌   | ❌      | Закрыта | Не спать, `displaysleepnow` |
| ✅/❌   | ❌      | Открыта | Не спать, экран работает  |

## Пороги батареи

- **Critical** (5%) — принудительный сон
- **Low** (20%) — разрешить сон если не на зарядке
