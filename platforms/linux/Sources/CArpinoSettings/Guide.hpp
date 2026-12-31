#pragma once
#include <QDialog>
#include <QJsonObject>

class QLabel;
class QPushButton;
class QProgressBar;
class QHBoxLayout;
class QVBoxLayout;
class PracticeTarget;

class GettingStarted final : public QDialog {
public:
    explicit GettingStarted(const QString &checkProgram);
    void receive(const QJsonObject &message);

protected:
    bool event(QEvent *event) override;

private:
    enum class Step { Open, Aim, Enable, Click, Done };
    Step step = Step::Open;
    Step previous = Step::Open;
    QVBoxLayout *root;
    QHBoxLayout *footer;
    QLabel *title, *body, *status, *mode, *hint, *counter;
    QPushButton *back, *next, *permissions;
    QProgressBar *progress;
    PracticeTarget *target;
    QString display, quick, confirm;
    QString freeKey = "M";
    QString availability;
    bool actions = false;
    bool aimed = false;
    bool finished = false;
    qint64 localRelease = 0, postedRelease = 0;
    void refresh();
    void go(Step destination);
    void checkClick();
    bool onTarget(const QJsonObject &message) const;
};
