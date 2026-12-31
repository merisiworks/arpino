#include "ConfigurationFiles.hpp"
#include <QDialogButtonBox>
#include <QDesktopServices>
#include <QFileDialog>
#include <QFileInfo>
#include <QLineEdit>
#include <QHeaderView>
#include <QJsonArray>
#include <QJsonDocument>
#include <QLabel>
#include <QPlainTextEdit>
#include <QPushButton>
#include <QTreeWidget>
#include <QVBoxLayout>
#include <cstdlib>

static QLabel *paragraph(const QString &message) {
    auto label = new QLabel;
    label->setTextFormat(Qt::PlainText);
    label->setWordWrap(true);
    label->setText(message);
    return label;
}

// The table is a summary. Keyboard and screen reader users can move to the
// details below for the full values, including arrays and added sections.
static bool confirm(QDialog *owner, const QJsonObject &review, bool restore) {
    QDialog dialog(owner);
    dialog.setObjectName("configurationReview");
    dialog.setWindowTitle(restore ? "Review Configuration Restore" : "Review Configuration Import");
    dialog.resize(740, 500);
    auto layout = new QVBoxLayout(&dialog);
    layout->setContentsMargins(16, 16, 16, 14);
    layout->setSpacing(10);
    const auto changes = review["changes"].toArray();
    const auto profile = review["profile"].toString();
    const QString platform = profile == "arpino" ? "Arpino" : profile == "macos" ? "Mac" :
                             profile == "windows" ? "Windows" : "Linux";
    auto heading = paragraph(QString("%1 configuration · %2 %3").arg(platform).arg(changes.size())
                             .arg(changes.size() == 1 ? "change" : "changes"));
    auto font = heading->font();
    font.setBold(true);
    font.setPointSizeF(font.pointSizeF() * 1.2);
    heading->setFont(font);
    layout->addWidget(heading);
    if (profile == "arpino") {
        layout->addWidget(paragraph("Command uses Super and Option uses Alt. An omitted grid shortcut uses Right Ctrl."));
    } else if (profile == "macos") {
        layout->addWidget(paragraph("Right Command taps use Right Ctrl. Right Option taps use Right Alt. "
                                    "Command in a chord uses Super. The pause shortcut stays as it is."));
    }
    auto table = new QTreeWidget;
    table->setAccessibleName("Configuration changes");
    table->setRootIsDecorated(false);
    table->setAlternatingRowColors(true);
    table->setUniformRowHeights(true);
    table->setHeaderLabels({"Setting", "Current", "Proposed"});
    table->header()->setSectionsMovable(false);
    table->header()->setSectionResizeMode(1, QHeaderView::Stretch);
    table->setColumnWidth(0, 320);
    for (const auto &entry : changes) {
        const auto row = entry.toObject();
        new QTreeWidgetItem(table, {row["path"].toString(), row["old"].toString(), row["new"].toString()});
    }
    layout->addWidget(table, 2);
    auto details = new QPlainTextEdit;
    details->setObjectName("changeDetails");
    details->setAccessibleName("Selected change");
    details->setReadOnly(true);
    details->setTabChangesFocus(true);
    QObject::connect(table, &QTreeWidget::currentItemChanged, details, [details](QTreeWidgetItem *item) {
        if (item) details->setPlainText(item->text(0) + "\nCurrent    " + item->text(1)
                                       + "\nProposed    " + item->text(2));
    });
    table->setCurrentItem(table->topLevelItem(0));
    layout->addWidget(details, 1);

    const QString backup = review["creates"].toBool() ? "This creates your first settings file."
        : review["repair"].toBool() ? "Arpino will back up the damaged file before replacing it."
                                    : "Arpino will back up your current file first.";
    const QString effect = restore ? "Restore replaces the entire configuration." : "Import replaces your settings file with the reviewed configuration.";
    layout->addWidget(paragraph(effect + " " + backup + " Settings will close."));
    auto buttons = new QDialogButtonBox(QDialogButtonBox::Cancel);
    auto apply = buttons->addButton(restore ? "Restore Configuration" : "Apply Import", QDialogButtonBox::AcceptRole);
    apply->setObjectName("applyReview");
    apply->setAutoDefault(false);
    layout->addWidget(buttons);
    auto cancel = buttons->button(QDialogButtonBox::Cancel);
    cancel->setDefault(true);
    cancel->setFocus();
    QObject::connect(buttons, &QDialogButtonBox::accepted, &dialog, &QDialog::accept);
    QObject::connect(buttons, &QDialogButtonBox::rejected, &dialog, &QDialog::reject);
    return dialog.exec() == QDialog::Accepted;
}

ConfigurationFiles::ConfigurationFiles(QDialog *owner, ArpinoSettingsFiles action, void *editor, bool recovery,
                                       const QString &configurationPath)
    : QGroupBox("Configuration files", owner), owner(owner), action(action), editor(editor) {
    auto layout = new QVBoxLayout(this);
    if (recovery) {
        layout->addWidget(paragraph("Arpino cannot use your current settings. Choose a Linux backup to review. "
                                    "Restoring saves a copy of the damaged file first."));
    } else {
        auto path = new QLineEdit(configurationPath);
        path->setReadOnly(true);
        path->setFrame(false);
        path->setAccessibleName("Settings file location");
        path->setToolTip(configurationPath);
        path->setCursorPosition(configurationPath.size());
        layout->addWidget(path);
    }
    auto row = new QHBoxLayout;
    auto button = [&](const QString &text, const QString &name, ArpinoFileOperation operation) {
        auto control = new QPushButton(text);
        control->setAccessibleName(name);
        control->setToolTip(name);
        control->setAutoDefault(false);
        connect(control, &QPushButton::clicked, this, [this, operation] { choose(operation); });
        row->addWidget(control);
        return control;
    };
    if (!recovery) {
        folderButton = new QPushButton("Open Folder");
        folderButton->setAutoDefault(false);
        folderButton->setAccessibleName("Open Settings Folder");
        connect(folderButton, &QPushButton::clicked, this, [this, configurationPath] {
            const QFileInfo file(configurationPath);
            const QFileInfo folder(file.absolutePath());
            if (!file.isAbsolute() || file.isSymLink() || !file.isFile() || folder.isSymLink() || !folder.isDir()
                || !QDesktopServices::openUrl(QUrl::fromLocalFile(folder.absoluteFilePath())))
                showStatus("Could not open the settings folder.");
        });
        row->addWidget(folderButton);
        button("Import…", "Import Configuration", ARPINO_FILE_IMPORT);
        button("Export…", "Export Configuration", ARPINO_FILE_EXPORT);
    }
    button("Restore…", "Restore Exported Configuration", ARPINO_FILE_RESTORE);
    row->addStretch();
    layout->addLayout(row);
    status = paragraph({});
    status->setObjectName("filesStatus");
    status->setAccessibleName("Configuration file status");
    status->hide();
    layout->addWidget(status);
}

void ConfigurationFiles::showStatus(const QString &text) {
    status->setText(text);
    status->setAccessibleDescription(text);
    status->setVisible(!text.isEmpty());
}

void ConfigurationFiles::setState(bool saved, bool draft) {
    for (auto button : findChildren<QPushButton *>())
        button->setEnabled(!draft && (button != folderButton || saved));
    showStatus(draft ? "Fix or discard invalid changes before using a file."
                     : saved ? "" : "Arpino creates this file when you make your first change.");
}

QJsonObject ConfigurationFiles::request(ArpinoFileOperation operation, const QString &argument) {
    char *reply = action(editor, operation, argument.toUtf8().constData());
    const auto result = reply ? QJsonDocument::fromJson(reply).object() : QJsonObject{};
    std::free(reply);
    return result;
}

void ConfigurationFiles::choose(ArpinoFileOperation operation) {
    const bool exporting = operation == ARPINO_FILE_EXPORT;
    const bool restore = operation == ARPINO_FILE_RESTORE;
    QFileDialog picker(owner, exporting ? "Export Configuration"
                              : restore ? "Restore Exported Configuration" : "Import Configuration");
    picker.setSupportedSchemes({"file"});
    picker.setOption(QFileDialog::DontResolveSymlinks);
    picker.setNameFilter("Arpino configuration (*.json *.JSON)");
    if (exporting) {
        picker.setAcceptMode(QFileDialog::AcceptSave);
        picker.setOption(QFileDialog::DontConfirmOverwrite); // The writer requires a new file.
        picker.setDefaultSuffix("json");
        picker.selectFile("Arpino.json");
    } else {
        picker.setFileMode(QFileDialog::ExistingFile);
    }
    if (picker.exec() != QDialog::Accepted) return;
    const auto selected = picker.selectedUrls();
    if (selected.size() != 1 || !selected.first().isLocalFile()) {
        showStatus("Choose a local JSON file.");
        return;
    }
    const auto result = request(operation, selected.first().toLocalFile());
    if (exporting) {
        showStatus(result["ok"].toBool() ? "Configuration exported."
                                         : result["error"].toString("Could not export the settings file."));
        return;
    }
    if (result["id"].toString().isEmpty() || result["changes"].toArray().isEmpty()) {
        showStatus(result["error"].toString("Could not review the settings file."));
        return;
    }
    if (!confirm(owner, result, restore)) {
        request(ARPINO_FILE_CANCEL);
        showStatus("Review cancelled. Your settings are unchanged.");
        return;
    }
    const auto applied = request(ARPINO_FILE_APPLY, result["id"].toString());
    // Close the old editor so the tray can reload the entire configuration,
    // including values without individual controls in this window.
    if (applied["ok"].toBool()) owner->accept();
    else showStatus(applied["error"].toString("Could not save the settings file."));
}
