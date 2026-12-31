#include "Settings.hpp"
#include <QCheckBox>
#include <QComboBox>
#include <QFormLayout>
#include <QGroupBox>
#include <QKeyEvent>
#include <QLabel>
#include <QPushButton>
#include <QTabWidget>
#include <QVBoxLayout>
#include <algorithm>
#include <array>

namespace {
// Only the focused Qt button can record. There is no global input tap here.
// Switching panes, moving focus or pressing Escape stops recording.
class Recorder final : public QPushButton {
public:
    std::function<void(const QKeyEvent &)> recorded;

    Recorder(const QString &name) : QPushButton("Record") {
        setAccessibleName("Record " + name + " shortcut");
        setCheckable(true);
        connect(this, &QPushButton::toggled, this, [this](bool active) {
            setText(active ? "Press keys…" : "Record");
            if (active) setFocus();
        });
    }
    bool event(QEvent *event) override {
        if (isChecked()) {
            if (event->type() == QEvent::FocusOut || event->type() == QEvent::Hide) setChecked(false);
            if (event->type() == QEvent::ShortcutOverride) {
                event->accept();
                return true;
            }
            if (event->type() == QEvent::KeyPress) {
                auto key = static_cast<QKeyEvent *>(event);
                switch (key->key()) {
                case Qt::Key_Tab:
                case Qt::Key_Backtab:
                    setChecked(false);
                    return QPushButton::event(event);
                case Qt::Key_Shift: case Qt::Key_Control: case Qt::Key_Alt:
                case Qt::Key_Meta: case Qt::Key_AltGr:
                    return true;
                default:
                    if (!key->isAutoRepeat()) {
                        setChecked(false);
                        if (key->key() != Qt::Key_Escape) recorded(*key);
                    }
                    return true;
                }
            }
        }
        return QPushButton::event(event);
    }
};
}

QComboBox *SettingsDialog::keyBox(const QString &name, const QString &which) {
    auto key = new QComboBox;
    for (const auto &code : keys[which].toArray()) key->addItem(code.toString(), code.toString());
    keyChoices.append(key);
    key->setAccessibleName(name);
    key->setSizeAdjustPolicy(QComboBox::AdjustToContents);
    key->setFocusPolicy(Qt::StrongFocus);
    return key;
}

QPushButton *SettingsDialog::singleKeyRecorder(QComboBox *key, const QString &name, const QString &path) {
    auto record = new Recorder(name);
    record->setObjectName(path + ".record");
    record->setAccessibleName("Record " + name);
    record->recorded = [this, key](const QKeyEvent &event) {
        const auto name = scanCodes.value(QString::number(event.nativeScanCode())).toString();
        if (event.modifiers() != Qt::NoModifier || name.isEmpty() || key->findData(name) < 0) {
            message("Press a single supported key without modifiers, or choose one from the list.", true);
            return;
        }
        if (key->currentData().toString() == name) review();
        else key->setCurrentIndex(key->findData(name));
    };
    return record;
}

void SettingsDialog::opening(QVBoxLayout *page, const QString &title, const QString &path) {
    auto group = new QGroupBox(title);
    page->addWidget(group);
    auto form = new QFormLayout(group);
    auto style = new QComboBox;
    style->setObjectName(path);
    style->setAccessibleName(title + " opening style");
    const bool pause = path == "shortcuts.pause";
    style->addItem("Tap Right Ctrl", "tap rightControl");
    style->addItem("Double-tap Right Ctrl", "doubleTap rightControl");
    style->addItem("Tap Right Alt", "tap rightOption");
    style->addItem("Double-tap Right Alt", "doubleTap rightOption");
    style->addItem("Key combination", "chord");
    style->addItem("Tap Right Shift", "tap rightShift");
    style->addItem("Double-tap Right Shift", "doubleTap rightShift");
    style->addItem("Tap Right Super", "tap rightCommand");
    style->addItem("Double-tap Right Super", "doubleTap rightCommand");
    if (!pause && path != "shortcuts.grid") style->addItem("Off", "off");
    if (pause) {
        style->setParent(group);
        style->hide();
    } else form->addRow("Open with", style);

    auto options = new QWidget;
    auto row = new QHBoxLayout(options);
    row->setContentsMargins(0, 0, 0, 0);
    auto combo = keyBox(title + " key", "opening");
    combo->setObjectName(path + ".key");
    auto record = new Recorder(title);
    const std::array<const char *, 4> names = {"control", "option", "shift", "command"};
    const std::array<const char *, 4> labels = {"Ctrl", "Alt", "Shift", "Super"};
    std::array<QCheckBox *, 4> modifiers;
    for (int i = 0; i < 4; ++i) {
        modifiers[i] = new QCheckBox(labels[i]);
        modifiers[i]->setAccessibleName(title + " " + labels[i]);
        row->addWidget(modifiers[i]);
    }
    row->addWidget(combo);
    row->addWidget(record);
    row->addStretch();
    form->addRow(options);

    auto changed = [=] {
        if (loading) return;
        const auto kind = style->currentData().toString();
        options->setVisible(kind == "chord");
        record->setChecked(false);
        if (kind == "chord") {
            QStringList parts;
            for (int i = 0; i < 4; ++i) if (modifiers[i]->isChecked()) parts.append(names[i]);
            parts.append(combo->currentData().toString());
            change(path, parts.join('+'));
        } else if (kind == "off") change(path, QJsonValue::Null);
        else change(path, kind);
    };
    connect(style, &QComboBox::currentIndexChanged, this, changed);
    connect(combo, &QComboBox::currentIndexChanged, this, changed);
    for (auto button : modifiers) connect(button, &QCheckBox::toggled, this, changed);
    record->recorded = [=](const QKeyEvent &event) {
        const auto name = scanCodes[QString::number(event.nativeScanCode())].toString();
        if (name.isEmpty() || combo->findData(name) < 0) {
            message("That key has no physical binding. Choose a key from the list.", true);
            return;
        }
        const auto flags = event.modifiers();
        const std::array<Qt::KeyboardModifier, 4> masks =
            {Qt::ControlModifier, Qt::AltModifier, Qt::ShiftModifier, Qt::MetaModifier};
        loading = true;
        for (int i = 0; i < 4; ++i) modifiers[i]->setChecked(flags.testFlag(masks[i]));
        combo->setCurrentIndex(combo->findData(name));
        loading = false;
        changed();
    };
    bind(path, [=](QJsonValue value) {
        const auto text = value.toString();
        const auto tap = style->findData(text);
        const bool chord = value.isString() && tap < 0;
        style->setCurrentIndex(chord ? style->findData("chord") : value.isNull() ? style->findData("off") : tap);
        auto parts = text.split('+');
        combo->setCurrentIndex(combo->findData(chord ? parts.takeLast() : QString("Space")));
        for (int i = 0; i < 4; ++i) modifiers[i]->setChecked(chord ? parts.contains(names[i]) : i != 3);
        record->setChecked(false);
        options->setVisible(chord);
    });
}

void SettingsDialog::shortcutsPane() {
    auto page = pane("Shortcuts", "preferences-desktop-keyboard-shortcuts",
                     "Choose how to open each mode. Repeat a Display modifier tap in an open grid "
                     "to switch between the display and the front window.");
    opening(page, "Display", "shortcuts.grid");
    opening(page, "Quick Mode", "shortcuts.quickMode");
    opening(page, "Free Mode", "shortcuts.freeMode");
    opening(page, "Pause and resume · preferred KDE shortcut", "shortcuts.pause");
    auto help = new QLabel("Use F13–F20 or a key with two modifiers including Ctrl or Super. "
                           "Opening combinations also reach the front app. Use Left Alt in combinations. "
                           "Enable the pause shortcut in the tray. Plasma controls its actual assignment.");
    help->setWordWrap(true);
    page->addWidget(help);
    auto defaults = new QPushButton("Restore Opening Defaults");
    defaults->setObjectName("defaultOpenings");
    connect(defaults, &QPushButton::clicked, this, [this] {
        useDefaults([](const QString &path) { return path.startsWith("shortcuts."); });
    });
    page->addWidget(defaults, 0, Qt::AlignLeft);
    page->addStretch();
    auto emergency = new QLabel("Emergency release    Left Ctrl + Right Ctrl + Escape");
    emergency->setTextInteractionFlags(Qt::TextSelectableByMouse);
    page->addWidget(emergency);
}

void SettingsDialog::actionsPane() {
    auto page = pane("Actions", "input-mouse",
                     "Choose a physical key or select Record and press one key without modifiers. "
                     "Turn on Pointer Actions in the tray to move and click.");
    auto actions = new QGroupBox("Click and cycle keys");
    auto grid = new QGridLayout(actions);
    const QStringList fields{"click", "doubleClick", "rightClick", "middleClick", "confirm", "nextAction",
                             "nextButton", "nextClickCount"};
    const QStringList labels{"Single-click", "Double-click", "Right-click", "Middle-click", "Confirm action",
                             "Cycle action", "Cycle button", "Cycle click count"};
    for (int i = 0; i < fields.size(); ++i) {
        const QString path = "actions." + fields[i];
        auto combo = keyBox(labels[i]);
        combo->setObjectName(path);
        auto label = new QLabel(labels[i]);
        label->setBuddy(combo);
        label->setWordWrap(true);
        auto record = singleKeyRecorder(combo, labels[i], path);
        const int column = 3 * (i / 4);
        grid->addWidget(label, i % 4, column);
        grid->addWidget(combo, i % 4, column + 1);
        grid->addWidget(record, i % 4, column + 2);
        bind(path, [=](QJsonValue value) {
            record->setChecked(false);
            combo->setCurrentIndex(combo->findData(value.toString()));
        });
        connect(combo, &QComboBox::currentIndexChanged, this, [=] { change(path, combo->currentData().toString()); });
    }
    page->addWidget(actions);
    actionHelp = new QLabel;
    actionHelp->setTextFormat(Qt::PlainText);
    actionHelp->setWordWrap(true);
    page->addWidget(actionHelp);
    auto drag = new QGroupBox("Dedicated drag key");
    drag->setObjectName("dedicatedDrag");
    drag->setCheckable(true);
    auto row = new QHBoxLayout(drag);
    auto key = keyBox("Drag key");
    key->setObjectName("dragKey");
    auto record = singleKeyRecorder(key, "Drag key", "dragKey");
    auto mode = new QComboBox;
    mode->setAccessibleName("Drag gesture");
    mode->addItems({"Toggle with two presses", "Hold until released"});
    row->addWidget(key);
    row->addWidget(record);
    row->addWidget(mode);
    row->addStretch();
    auto dragChanged = [=] {
        if (!drag->isChecked()) { change("drag", QJsonValue::Null); return; }
        change("drag", QJsonObject{{"key", key->currentData().toString()},
                                          {"gesture", mode->currentIndex() ? "hold" : "toggle"}});
    };
    connect(drag, &QGroupBox::toggled, this, dragChanged);
    connect(key, &QComboBox::currentIndexChanged, this, dragChanged);
    connect(mode, &QComboBox::currentIndexChanged, this, dragChanged);
    bind("drag", [=](QJsonValue value) {
        record->setChecked(false);
        drag->setChecked(value.isObject());
        key->setCurrentIndex(key->findData(value.toObject()["key"].toString("U")));
        mode->setCurrentIndex(value.toObject()["gesture"] == "hold" ? 1 : 0);
    });
    auto recommended = new QPushButton("Use Recommended Layout");
    recommended->setObjectName("recommendedActions");
    recommended->setToolTip("Restore click, confirmation and cycle keys. Keep your drag key and opening shortcuts.");
    connect(recommended, &QPushButton::clicked, this, [=] {
        const auto layout = defaults["actions"].toObject();
        if (drag->isChecked() && std::any_of(layout.begin(), layout.end(),
            [key](const QJsonValue &value) { return value.toString() == key->currentData().toString(); })) {
            message("Choose a different drag key before using the recommended click layout.", true);
            return;
        }
        useDefaults([](const QString &path) { return path.startsWith("actions."); });
    });
    page->addWidget(recommended, 0, Qt::AlignLeft);
    page->addWidget(drag);
    page->addStretch();
}

void SettingsDialog::freeKeysPane() {
    auto page = pane("Free Mode keys", "input-keyboard",
                     "Choose a physical key or select Record and press one key without modifiers. "
                     "Hold the key in Free Mode and release it to stop. Escape cancels a recording.");
    auto tabs = new QTabWidget;
    tabs->setAccessibleName("Free Mode controls");
    tabs->setObjectName("freeGroups");
    page->addWidget(tabs);

    using Binding = std::pair<const char *, const char *>;
    auto group = [this, tabs](const QString &title, std::initializer_list<Binding> bindings) {
        auto panel = new QWidget;
        auto form = new QFormLayout(panel);
        form->setContentsMargins(18, 16, 18, 16);
        form->setHorizontalSpacing(22);
        form->setVerticalSpacing(12);
        form->setLabelAlignment(Qt::AlignLeft | Qt::AlignVCenter);
        for (auto [leaf, text] : bindings) {
            const QString label = text;
            const QString path = "freeMode.keys." + QString(leaf);
            const auto fallback = defaults["freeMode"].toObject()["keys"].toObject().value(leaf).toString();
            auto row = new QHBoxLayout;
            auto key = keyBox(label, path.contains(".scroll") ? "scroll" : "free");
            key->setObjectName(path);
            auto record = singleKeyRecorder(key, label, path);
            row->addWidget(key);
            row->addWidget(record);
            row->addStretch();
            form->addRow(label, row);
            bind(path, [key, record, fallback](QJsonValue value) {
                key->setCurrentIndex(key->findData(value.toString(fallback)));
                record->setChecked(false);
            });
            connect(key, &QComboBox::currentIndexChanged, this, [this, key, path] {
                change(path, key->currentData().toString());
            });
        }
        tabs->addTab(panel, title);
    };
    group("Move", {{"up", "Move up"}, {"down", "Move down"},
                   {"left", "Move left"}, {"right", "Move right"}});
    group("Speed", {{"slow", "Precision"}, {"fast2x", "2× speed"},
                    {"fast4x", "4× speed"}, {"fast8x", "8× speed"}});
    group("Scroll", {{"scrollUp", "Scroll up"}, {"scrollDown", "Scroll down"},
                     {"scrollLeft", "Scroll left"}, {"scrollRight", "Scroll right"}});
    group("Mouse buttons", {{"leftButton", "Hold primary button"}, {"rightButton", "Hold secondary button"},
                            {"middleButton", "Hold middle button"}, {"backButton", "Hold back button"},
                            {"forwardButton", "Hold forward button"}});
    auto reset = new QPushButton("Use Default Free Mode Keys");
    reset->setObjectName("defaultFreeKeys");
    connect(reset, &QPushButton::clicked, this, [this] {
        useDefaults([](const QString &path) { return path.startsWith("freeMode.keys."); });
    });
    page->addWidget(reset, 0, Qt::AlignLeft);
    page->addStretch();
}
