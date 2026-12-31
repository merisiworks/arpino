#pragma once
#include "arpino_settings.h"
#include <QGroupBox>
#include <QJsonObject>

class QDialog;
class QLabel;
class QPushButton;

class ConfigurationFiles final : public QGroupBox {
public:
    ConfigurationFiles(QDialog *owner, ArpinoSettingsFiles action, void *editor, bool recovery = false,
                       const QString &configurationPath = {});
    void setState(bool saved, bool draft);

private:
    QDialog *owner;
    ArpinoSettingsFiles action;
    void *editor;
    QPushButton *folderButton = nullptr;
    QLabel *status;
    void showStatus(const QString &text);
    QJsonObject request(ArpinoFileOperation operation, const QString &argument = {});
    void choose(ArpinoFileOperation operation);
};
