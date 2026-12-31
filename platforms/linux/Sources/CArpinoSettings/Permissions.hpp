#pragma once
#include <QDialog>
#include <QProcess>
#include <QTimer>

class QLabel;
class QScrollArea;

// The helper never opens an input device. A fresh, passive sibling process
// performs exactly the same checks as the command line.
class PermissionsDialog final : public QDialog {
public:
    explicit PermissionsDialog(const QString &program, QWidget *parent = nullptr);
    ~PermissionsDialog() override;

private:
    QLabel *heading, *nextLaunch;
    QScrollArea *results;
    QPushButton *refresh;
    QProcess check;
    QTimer timeout;
    void start();
    void finish(bool validExit, int code);
    bool present(const QByteArray &bytes, int code);
};
