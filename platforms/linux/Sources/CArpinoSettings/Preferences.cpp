#include "Settings.hpp"
#include "ConfigurationFiles.hpp"
#include "Preview.hpp"
#include "DesktopAccessibility.hpp"
#include <QApplication>
#include <QButtonGroup>
#include <QCheckBox>
#include <QColorDialog>
#include <QComboBox>
#include <QDoubleSpinBox>
#include <QFormLayout>
#include <QGroupBox>
#include <QLabel>
#include <QPushButton>
#include <QRadioButton>
#include <QSignalBlocker>
#include <QToolButton>
#include <QVBoxLayout>

void SettingsDialog::generalPane(ArpinoLoginUpdate login) {
    auto page = pane("General", "preferences-system",
                     "Arpino pauses keyboard listening while Settings is open.");
    page->setSpacing(7);
    auto targeting = new QHBoxLayout;
    auto group = new QGroupBox("Target guidance");
    auto options = new QVBoxLayout(group);
    options->setSpacing(4);
    auto guided = new QRadioButton("Guided");
    auto exact = new QRadioButton("Off");
    auto move = new QCheckBox("Move the pointer to the only control in the chosen cell");
    guided->setObjectName("guided");
    exact->setObjectName("exact");
    move->setObjectName("automaticMove");
    auto detail = [](const QString &text) {
        auto label = new QLabel(text);
        label->setWordWrap(true);
        label->setContentsMargins(24, 0, 8, 0);
        return label;
    };
    options->addWidget(guided);
    options->addWidget(detail("Tab cycles suggestions. An action key confirms."));
    auto indent = new QHBoxLayout;
    indent->addSpacing(18);
    indent->addWidget(move);
    options->addLayout(indent);
    options->addWidget(exact);
    exactHelp = detail({});
    exactHelp->setTextFormat(Qt::PlainText);
    options->addWidget(exactHelp);
    targeting->addWidget(group, 3);
    targeting->addWidget(new DesktopAccessibility, 2);
    page->addLayout(targeting);
    bind("controls.guided", [=](QJsonValue value) {
        guided->setChecked(value.toBool());
        exact->setChecked(!value.toBool());
        move->setEnabled(value.toBool());
    });
    bind("controls.moveToOnlyControl", [move](QJsonValue value) { move->setChecked(value.toBool()); });
    connect(guided, &QRadioButton::toggled, this, [this, move](bool checked) {
        move->setEnabled(checked);
        change("controls.guided", checked);
    });
    connect(move, &QCheckBox::toggled, this, [this](bool checked) { change("controls.moveToOnlyControl", checked); });
    auto preferences = new QHBoxLayout;
    auto loupe = new QGroupBox("Loupe");
    auto magnification = new QFormLayout(loupe);
    magnification->setFieldGrowthPolicy(QFormLayout::FieldsStayAtSizeHint);
    auto enlarge = new QCheckBox("Enlarge the chosen square");
    enlarge->setObjectName("enlargeSquare");
    magnification->addRow(enlarge);
    auto zoom = number(magnification, "Magnification", "loupe.magnification", 1.1, 2.5, 0.1, 1, "×");
    auto note = new QLabel("Share a display from the tray. Pausing or locking ends sharing.");
    note->setWordWrap(true);
    magnification->addRow(note);
    bind("loupe.enabled", [enlarge, zoom](QJsonValue value) {
        enlarge->setChecked(value.toBool());
        zoom->setEnabled(value.toBool());
    });
    connect(enlarge, &QCheckBox::toggled, this, [this, zoom](bool checked) {
        zoom->setEnabled(checked);
        change("loupe.enabled", checked);
    });
    preferences->addWidget(loupe, 1);
    auto startup = new QGroupBox("Login");
    auto startupOptions = new QVBoxLayout(startup);
    auto open = new QCheckBox("Open Arpino at login");
    open->setObjectName("openAtLogin");
    auto loginNote = detail({});
    loginNote->setTextFormat(Qt::PlainText);
    loginNote->setObjectName("loginStatus");
    startupOptions->addWidget(open);
    startupOptions->addWidget(loginNote);
    startupOptions->addStretch();
    preferences->addWidget(startup, 1);
    page->addLayout(preferences);
    auto refresh = [open, loginNote, login](int request) {
        const int state = login ? login(request) : -2;
        const QSignalBlocker block(open);
        open->setChecked(state == 1);
        open->setEnabled(state == 0 || state == 1);
        if (state == -2) loginNote->setText("Available in the installed app.");
        else if (state == -1) loginNote->setText("Check the existing entry in System Settings → Autostart.");
        else if (request >= 0 && state != request)
            loginNote->setText("Could not change login settings. Check your autostart folder.");
        else loginNote->setText("Uses your saved Pointer Actions choice when you sign in to Plasma on Wayland.");
        open->setAccessibleDescription(loginNote->text());
    };
    refresh(-1);
    connect(open, &QCheckBox::toggled, this, [refresh](bool enabled) { refresh(enabled ? 1 : 0); });
    connect(qApp, &QGuiApplication::applicationStateChanged, this, [refresh](Qt::ApplicationState state) {
        if (state == Qt::ApplicationActive) refresh(-1);
    });
    page->addWidget(configurationFiles);
    page->addStretch();

}

void SettingsDialog::gridPane() {
    auto page = pane("Grid keys", "view-grid",
                     "Each row follows a physical keyboard position. Choose a key already in the grid "
                     "to swap two positions. The overlay uses the letters on your current keyboard layout.");
    auto grid = new QGridLayout;
    grid->setHorizontalSpacing(12);
    grid->setVerticalSpacing(12);
    page->addLayout(grid);
    QList<QComboBox *> boxes;
    for (int i = 0; i < 16; ++i) {
        auto key = keyBox(QString("Grid row %1, column %2").arg(1 + i / 4).arg(1 + i % 4), "grid");
        key->setObjectName(QString("gridKey%1").arg(i));
        boxes.append(key);
        grid->addWidget(key, i / 4, i % 4);
    }
    for (int index = 0; index < 16; ++index) {
        connect(boxes[index], &QComboBox::currentIndexChanged, this, [=] {
            if (loading) return;
            const auto value = boxes[index]->currentData().toString();
            const auto previous = patch.value("grid.keys").toArray(saved["grid.keys"].toArray());
            const auto old = previous.at(index / 4).toArray().at(index % 4).toString();
            for (int i = 0; i < 16; ++i) {
                if (i != index && boxes[i]->currentData().toString() == value) {
                    const QSignalBlocker block(boxes[i]);
                    boxes[i]->setCurrentIndex(boxes[i]->findData(old));
                    break;
                }
            }
            QJsonArray matrix;
            for (int row = 0; row < 4; ++row) {
                QJsonArray line;
                for (int col = 0; col < 4; ++col) line.append(boxes[4 * row + col]->currentData().toString());
                matrix.append(line);
            }
            change("grid.keys", matrix);
        });
    }
    bind("grid.keys", [=](QJsonValue value) {
        for (int i = 0; i < 16; ++i)
            boxes[i]->setCurrentIndex(boxes[i]->findData(value.toArray().at(i / 4).toArray().at(i % 4).toString()));
    });
    auto repeat = new QHBoxLayout;
    auto label = new QLabel("Repeat the last Continuous Grid click");
    auto key = keyBox("Repeat click", "repeat");
    key->setObjectName("grid.repeatKey");
    label->setBuddy(key);
    auto record = singleKeyRecorder(key, "Repeat click", "grid.repeatKey");
    repeat->addWidget(label);
    repeat->addWidget(key);
    repeat->addWidget(record);
    repeat->addStretch();
    page->addLayout(repeat);
    bind("grid.repeatKey", [=](QJsonValue value) {
        key->setCurrentIndex(key->findData(value.toString()));
        record->setChecked(false);
    });
    connect(key, &QComboBox::currentIndexChanged, this, [=] { change("grid.repeatKey", key->currentData().toString()); });
    auto reset = new QPushButton("Use Default Grid");
    reset->setObjectName("defaultGrid");
    connect(reset, &QPushButton::clicked, this, [this] {
        useDefaults([](const QString &path) { return path.startsWith("grid."); });
    });
    page->addWidget(reset, 0, Qt::AlignLeft);
    page->addStretch();
}

QWidget *SettingsDialog::number(QFormLayout *form, const QString &title, const QString &path,
                            double low, double high, double step, int decimals, const QString &suffix) {
    auto field = new QDoubleSpinBox;
    field->setObjectName(path);
    field->setAccessibleName(title);
    field->setDecimals(decimals);
    field->setRange(low, high);
    field->setSingleStep(step);
    field->setSuffix(suffix);
    field->setKeyboardTracking(false);
    field->setMinimumWidth(118);
    form->addRow(title, field);
    bind(path, [field](QJsonValue value) { field->setValue(value.toDouble()); });
    connect(field, &QDoubleSpinBox::valueChanged, this, [=](double value) { change(path, value); });
    return field;
}

void SettingsDialog::movementPane() {
    auto page = pane("Movement", "transform-move",
                     "In Free Mode, hold a direction to move. Acceleration sets the time it takes to "
                     "reach full speed. An idle timeout of zero keeps Free Mode open.");
    page->setSpacing(10);
    auto group = new QGroupBox("Free Mode");
    auto form = new QFormLayout(group);
    form->setFieldGrowthPolicy(QFormLayout::FieldsStayAtSizeHint);
    number(form, "Pointer speed", "freeMode.speed", 0.1, 10000, 50, 1, " px/s");
    number(form, "Acceleration", "freeMode.easeInMilliseconds", 0, 2000, 25, 0, " ms");
    number(form, "Idle timeout", "freeMode.closeAfterSeconds", 0, 3600, 1, 1, " s");
    number(form, "Continuous scroll speed", "freeMode.scrollSpeed", 0.1, 10000, 50, 1, " px/s");
    number(form, "Scroll step", "freeMode.scrollLines", 1, 100, 1, 0, " lines");
    page->addWidget(group);
    auto other = new QGroupBox("Nudge");
    auto steps = new QFormLayout(other);
    steps->setFieldGrowthPolicy(QFormLayout::FieldsStayAtSizeHint);
    auto help = new QLabel("Hold the final grid key or a click key, then use the arrows to adjust the point. "
                           "Releasing the held key can click when Pointer Actions are on.");
    help->setWordWrap(true);
    steps->addRow(help);
    number(steps, "Nudge step", "nudge.step", 1, 100, 1, 0, " px");
    number(steps, "Hold time", "nudge.holdMilliseconds", 100, 1000, 10, 0, " ms");
    auto wasd = new QCheckBox;
    nudgeDirections = wasd;
    wasd->setObjectName("nudge.wasd");
    steps->addRow(wasd);
    bind(wasd->objectName(), [wasd](QJsonValue value) { wasd->setChecked(value.toBool()); });
    connect(wasd, &QCheckBox::toggled, this, [this, wasd](bool enabled) { change(wasd->objectName(), enabled); });
    auto reset = new QPushButton("Use Default Nudge Settings");
    reset->setObjectName("defaultNudge");
    connect(reset, &QPushButton::clicked, this, [this] {
        useDefaults([](const QString &path) {
            return path == "nudge.step" || path == "nudge.holdMilliseconds" ||
                   path == "nudge.wasd";
        });
    });
    steps->addRow(reset);
    steps->setAlignment(reset, Qt::AlignLeft);
    page->addWidget(other);
    page->addStretch();
}

void SettingsDialog::updateColorway() {
    const QSignalBlocker blocked(colorways);
    QString name = "Custom";
    colorways->setExclusive(false);
    for (auto button : colorways->buttons()) {
        const auto colors = button->property("colors").toJsonObject();
        bool matches = !colors.isEmpty();
        for (auto it = colors.begin(); it != colors.end() && matches; ++it) {
            const auto key = it.key();
            const auto value = patch.value(key).toString(saved.value(key).toString());
            matches = key == "appearance.colorway" ? value == it.value().toString()
                                                   : fromRGBA(value) == fromRGBA(it.value().toString());
        }
        button->setChecked(matches);
        if (matches) name = button->text();
    }
    colorways->setExclusive(true);
    paletteName->setText("Colorway · " + name);
}

void SettingsDialog::appearancePane(const QJsonArray &palettes) {
    auto page = pane("Appearance", "preferences-desktop-color",
                     "A colorway sets both palettes. Preview high contrast to see the colors used in that mode.");
    auto layout = new QHBoxLayout;
    layout->setSpacing(24);
    page->addLayout(layout, 1);
    auto form = new QFormLayout;
    form->setLabelAlignment(Qt::AlignLeft | Qt::AlignVCenter);
    form->setVerticalSpacing(8);
    layout->addLayout(form);
    auto sample = new QVBoxLayout;
    paletteName = new QLabel;
    paletteName->setObjectName("paletteName");
    sample->addWidget(paletteName);
    auto strip = new QHBoxLayout;
    strip->setSpacing(4);
    sample->addLayout(strip);
    colorways = new QButtonGroup(this);
    auto addPalette = [this, strip](const QString &name, const QJsonObject &colors) {
        auto choice = new QToolButton;
        choice->setObjectName("colorway-" + name);
        choice->setText(name);
        choice->setToolTip(name);
        choice->setAccessibleName(name);
        choice->setProperty("colors", colors);
        choice->setCheckable(true);
        choice->setFocusPolicy(Qt::StrongFocus);
        choice->setSizePolicy(QSizePolicy::Expanding, QSizePolicy::Fixed);
        choice->setIconSize({24, 20});
        QPixmap swatch(24, 20);
        swatch.fill(Qt::transparent);
        QPainter painter(&swatch);
        int x = 0;
        for (auto path : {"appearance.colors.backdrop", "appearance.colors.border", "appearance.colors.labels"}) {
            painter.fillRect(x, 0, 8, 20, fromRGBA(colors[path].toString()));
            x += 8;
        }
        painter.end();
        choice->setIcon(QIcon(swatch));
        colorways->addButton(choice);
        strip->addWidget(choice);
    };
    number(form, "Opacity", "appearance.opacity", 0.1, 1, 0.05, 2);
    number(form, "Label size", "appearance.fontSize", 1, 72, 1, 1, " pt");
    number(form, "Border width", "appearance.lineWidth", 0.01, 10, 0.25, 2, " pt");

    number(form, "Cell lines", "appearance.cellLineWidth", 0.01, 10, 0.25, 2, " pt");
    number(form, "Mark size", "appearance.markSize", 6, 64, 1, 1, " pt");
    number(form, "Mark lines", "appearance.markLineWidth", 0.01, 10, 0.25, 2, " pt");

    auto color = [=](const QString &name, const QString &path) {
        auto button = new QPushButton;
        button->setObjectName(path);
        button->setAccessibleName(name + " colour");
        auto show = [button](QJsonValue value) {
            const auto text = value.toString();
            QPixmap swatch(24, 16);
            swatch.fill(fromRGBA(text));
            button->setIcon(QIcon(swatch));
            button->setText(text);
            button->setAccessibleDescription(text);
        };
        bind(path, show);
        connect(button, &QPushButton::clicked, this, [=] {
            const auto selected = QColorDialog::getColor(fromRGBA(button->text()), this, name + " colour",
                                                          QColorDialog::ShowAlphaChannel | QColorDialog::DontUseNativeDialog);
            if (selected.isValid()) {
                const auto value = toRGBA(selected);
                show(value);
                change(path, value);
            }
        });
        form->addRow(name, button);
    };
    color("Grid border", "appearance.colors.border");
    color("Selection", "appearance.colors.selection");
    color("Label text", "appearance.colors.labels");
    color("Label backing", "appearance.colors.labelPlate");
    color("Background", "appearance.colors.backdrop");
    // A palette also changes secondary text, grid lines and the contrast
    // variant. Keep them in the same draft as the individual swatches.
    for (const auto &entry : palettes) {
        const auto colors = entry.toObject()["colors"].toObject();
        for (auto it = colors.begin(); it != colors.end(); ++it) {
            const auto path = it.key();
            if (!restore.count(path)) bind(path, [](QJsonValue) {});
        }
    }
    for (const auto &entry : palettes) {
        const auto object = entry.toObject();
        addPalette(object["name"].toString(), object["colors"].toObject());
    }
    // AT-SPI's Toggle changes the check state without emitting clicked.
    connect(colorways, &QButtonGroup::buttonToggled, this, [this](QAbstractButton *choice, bool checked) {
        if (!checked || loading) return;
        const auto colors = choice->property("colors").toJsonObject();
        loading = true;
        for (auto it = colors.begin(); it != colors.end(); ++it) {
            const auto key = it.key();
            restore.at(key)(it.value());
            if (saved.value(key) == it.value()) patch.remove(key);
            else patch[key] = it.value();
        }
        loading = false;
        review();
    });
    auto toggle = [=](const QString &label, const QString &id, const QString &path) {
        auto box = new QCheckBox(label);
        box->setObjectName(id);
        bind(path, [box](QJsonValue value) { box->setChecked(value.toBool()); });
        connect(box, &QCheckBox::toggled, this, [=](bool checked) { change(path, checked); });
        form->addRow(box);
        return box;
    };
    toggle("Rainbow edge glow", "edgeGlow", "appearance.edgeGlow");
    toggle("Show on-screen hints", "hints", "appearance.hints");
    toggle("UI animations", "uiAnimations", "appearance.animations");
    toggle("Blur behind grid", "translucent", "appearance.translucent")
        ->setToolTip("Keep this off to see sharp text and controls through the grid. Opacity still applies.");

    preview = new GridPreview;
    sample->addWidget(preview, 1);
    highContrast = new QCheckBox("Preview high contrast");
    highContrast->setObjectName("contrastPreview");
    auto previewControls = new QHBoxLayout;
    previewControls->addWidget(highContrast);
    previewControls->addStretch();
    replay = new QPushButton("Replay opening");
    replay->setObjectName("replayOpening");
    previewControls->addWidget(replay);
    sample->addLayout(previewControls);
    connect(replay, &QPushButton::clicked, this, [this] {
        review(); // Recheck Plasma's reduced motion setting on each replay.
        if (replay->isEnabled()) preview->play();
    });
    layout->addLayout(sample, 1);
    connect(highContrast, &QCheckBox::toggled, this, [this] { review(); });
    auto reset = new QPushButton("Use Default Appearance");
    reset->setObjectName("defaultAppearance");
    connect(reset, &QPushButton::clicked, this, [this] {
        useDefaults([](const QString &path) { return path.startsWith("appearance."); });
    });
    page->addWidget(reset, 0, Qt::AlignLeft);
}
