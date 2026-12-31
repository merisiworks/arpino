#pragma once
#include "arpino_settings.h"
#include <QDialog>
#include <QJsonArray>
#include <QJsonObject>
#include <functional>
#include <map>

class GridPreview;
class ConfigurationFiles;
class QButtonGroup;
class QCheckBox;
class QComboBox;
class QFormLayout;
class QLabel;
class QListWidget;
class QStackedWidget;
class QVBoxLayout;

class SettingsDialog final : public QDialog {
public:
    SettingsDialog(const QJsonObject &initial, ArpinoSettingsUpdate update,
                   ArpinoSettingsFiles files, void *editor, ArpinoLoginUpdate login = nullptr);
    void setLegend(const QJsonObject &labels);

private:
    const QJsonObject config, defaults, scanCodes;
    const QJsonObject keys;
    const QJsonObject baseLabels;
    QList<QComboBox *> keyChoices;
    QLabel *exactHelp, *actionHelp;
    QCheckBox *nudgeDirections;
    ArpinoSettingsUpdate update;
    void *editor;

    QListWidget *sections;
    QStackedWidget *panes;
    QPushButton *undo, *redo, *cancel;
    QLabel *status;
    ConfigurationFiles *configurationFiles;
    bool savedFile;
    GridPreview *preview = nullptr;
    QPushButton *replay;
    QLabel *paletteName;
    QButtonGroup *colorways;
    QCheckBox *highContrast;
    QJsonObject saved, patch;
    std::map<QString, std::function<void(QJsonValue)>> restore;
    bool loading = true;

    void reject() override;
    void keyPressEvent(QKeyEvent *event) override;
    void resetDraft();
    void useDefaults(const std::function<bool(const QString &)> &includes);
    void review();
    void sync(const QJsonObject &reply, bool reload);
    void history(bool forward);
    QJsonObject call(const char *changes);
    void message(const QString &text, bool error = false);
    void bind(const QString &path, std::function<void(QJsonValue)> setValue);
    void change(const QString &path, const QJsonValue &value);

    QVBoxLayout *pane(const QString &title, const QString &icon, const QString &description);
    QComboBox *keyBox(const QString &name, const QString &which = "action");
    QPushButton *singleKeyRecorder(QComboBox *key, const QString &name, const QString &path);
    QWidget *number(QFormLayout *form, const QString &title, const QString &path,
                double low, double high, double step, int decimals, const QString &suffix = {});
    void opening(QVBoxLayout *page, const QString &title, const QString &path);
    void generalPane(ArpinoLoginUpdate login);
    void shortcutsPane();
    void actionsPane();
    void gridPane();
    void movementPane();
    void freeKeysPane();
    void appearancePane(const QJsonArray &palettes);
    void updateColorway();
};
