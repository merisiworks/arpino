#pragma once
#include <QGroupBox>

class QCheckBox;
class QLabel;

// This is a desktop preference, independent of the layout and Pointer Actions.
class DesktopAccessibility final : public QGroupBox {
public:
    DesktopAccessibility();

private:
    QCheckBox *enabled;
    QLabel *detail;
    bool busy = false;
    void refresh(int requested = -1);
    void confirm(bool value);
    void setEnabledOnDesktop(bool value);
    void showEvent(QShowEvent *event) override;
};
