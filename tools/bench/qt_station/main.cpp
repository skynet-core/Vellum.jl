#include <QAbstractListModel>
#include <QCoreApplication>
#include <QCryptographicHash>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QFile>
#include <QGuiApplication>
#include <QImage>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQmlEngine>
#include <QQuickItem>
#include <QQuickRenderControl>
#include <QQuickRenderTarget>
#include <QQuickWindow>
#include <QTimer>
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <functional>

class Stations final : public QAbstractListModel {
  Q_OBJECT
  Q_PROPERTY(int count READ count CONSTANT)
  Q_PROPERTY(int selected READ selected NOTIFY selectedChanged)
  Q_PROPERTY(bool reversed READ reversed NOTIFY reversedChanged)
public:
  enum { IdRole = Qt::UserRole + 1 };
  explicit Stations(int row_count) : row_count_(row_count) {}
  int rowCount(const QModelIndex &parent = QModelIndex()) const override {
    return parent.isValid() ? 0 : row_count_;
  }
  QVariant data(const QModelIndex &index, int role) const override {
    ++reads_;
    if (!index.isValid() || index.row() < 0 || index.row() >= row_count_ ||
        role != IdRole)
      return {};
    return reversed_ ? row_count_ - index.row() : index.row() + 1;
  }
  QHash<int, QByteArray> roleNames() const override {
    return {{IdRole, "recordId"}};
  }
  int count() const { return row_count_; }
  int selected() const { return selected_; }
  bool reversed() const { return reversed_; }
  long long reads() const { return reads_; }
  void resetForward() {
    beginResetModel();
    reversed_ = false;
    selected_ = 0;
    endResetModel();
    emit reversedChanged();
    emit selectedChanged();
  }
  void select(int id) {
    selected_ = id;
    emit selectedChanged();
  }
  void reverseOrder() {
    beginResetModel();
    reversed_ = !reversed_;
    endResetModel();
    emit reversedChanged();
  }
signals:
  void selectedChanged();
  void reversedChanged();

private:
  int row_count_;
  int selected_ = 0;
  bool reversed_ = false;
  mutable long long reads_ = 0;
};

static void fail(const char *message) {
  std::fprintf(stderr, "ERROR: %s\n", message);
  std::exit(2);
}

int main(int argc, char **argv) {
  QGuiApplication app(argc, argv);
  if (argc != 3)
    fail("usage: qt_station Station.qml row_count");
  bool ok = false;
  int row_count = QString::fromLocal8Bit(argv[2]).toInt(&ok);
  if (!ok || (row_count != 10000 && row_count != 100000))
    fail("expected 10000 or 100000 rows");
  QQuickWindow::setGraphicsApi(QSGRendererInterface::Software);
  QQuickRenderControl control;
  QQuickWindow window(&control);
  window.setGeometry(0, 0, 480, 420);
  QImage target_image(480, 420, QImage::Format_ARGB32_Premultiplied);
  target_image.fill(Qt::transparent);
  target_image.setDevicePixelRatio(1.0);
  window.setRenderTarget(QQuickRenderTarget::fromPaintDevice(&target_image));
  Stations model(row_count);
  QQmlEngine engine;
  engine.rootContext()->setContextProperty("stationModel", &model);
  QQmlComponent component(&engine,
                          QUrl::fromLocalFile(QString::fromLocal8Bit(argv[1])));
  if (component.isError()) {
    std::fprintf(stderr, "QML: %s\n",
                 component.errorString().toLocal8Bit().constData());
    return 2;
  }
  QObject *object = component.create();
  if (!object) {
    std::fprintf(stderr, "QML: %s\n",
                 component.errorString().toLocal8Bit().constData());
    return 2;
  }
  auto root = qobject_cast<QQuickItem *>(object);
  if (!root)
    fail("QML root is not an item");
  root->setParentItem(window.contentItem());
  auto list = root->findChild<QQuickItem *>("stationList");
  if (!list)
    fail("ListView missing");
  long long requests = 0, changes = 0;
  QObject::connect(&control, &QQuickRenderControl::renderRequested,
                   [&] { ++requests; });
  QObject::connect(&control, &QQuickRenderControl::sceneChanged,
                   [&] { ++changes; });
  auto render = [&] {
    QCoreApplication::processEvents();
    control.polishItems();
    control.sync();
    control.render();
  };
  auto verify = [&] {
    if (model.selected() != 3 || !model.reversed())
      fail("selection/order mismatch");
    if (root->property("fraction").toDouble() != 0.6)
      fail("column resize mismatch");
    QQuickItem *content =
        qvariant_cast<QQuickItem *>(list->property("contentItem"));
    if (!content)
      fail("ListView content missing");
    const double offset = list->property("contentY").toDouble();
    int visible = 0, chosen = 0;
    QList<std::pair<double, int>> ids;
    for (QQuickItem *item : content->childItems()) {
      if (item->objectName() != "stationRow")
        continue;
      double y = item->y() - offset;
      if (y >= 348 || y + item->height() <= 0)
        continue;
      ++visible;
      int id = item->property("stableId").toInt();
      ids.append({y, id});
      if (item->property("chosen").toBool()) {
        ++chosen;
        if (id != 3)
          fail("wrong selected delegate");
      }
    }
    std::sort(ids.begin(), ids.end());
    if (visible != 15 || chosen != 1)
      fail("incorrect visible or selected count");
    for (int i = 0; i < 15; ++i)
      if (ids[i].second != 15 - i)
        fail("visible delegates differ from expected IDs 15:1");
    if (target_image.isNull() || target_image.pixelColor(20, 20).alpha() == 0)
      fail("software frame was not drawn");
    return visible;
  };
  std::printf("# Qt %s; software QQuickRenderControl to 480x420 QImage; 5 "
              "warmups + 30 samples\n",
              qVersion());
  std::printf("records\tsample\tedit_ns\trender_copy_ns\tvisible\tactive_"
              "delegates\tdata_reads\timage_sha256\n");
  for (int i = 0; i < 35; ++i) {
    model.resetForward();
    root->setProperty("fraction", 0.35);
    list->setProperty("contentY", 0.0);
    render();
    if (target_image.pixelColor(200, 360) == QColor("#b3d9f0"))
      fail("reset still shows selected fill");
    long long readBefore = model.reads();
    QElapsedTimer timer;
    timer.start();
    model.select(3);
    model.reverseOrder();
    list->setProperty("contentY", double(row_count - 15) * 24.0);
    root->setProperty("fraction", 0.6);
    const qint64 edit = timer.nsecsElapsed();
    timer.restart();
    render();
    QImage copied = target_image.copy();
    const qint64 paint = timer.nsecsElapsed();
    if (copied.isNull() || copied.pixelColor(200, 360) != QColor("#b3d9f0"))
      fail("copied selected row pixels are incorrect");
    int visible = verify();
    if (i >= 5) {
      QByteArray bytes(reinterpret_cast<const char *>(copied.constBits()),
                       copied.sizeInBytes());
      QByteArray hash =
          QCryptographicHash::hash(bytes, QCryptographicHash::Sha256).toHex();
      std::printf("%d\t%d\t%lld\t%lld\t%d\t%d\t%lld\t%s\n", row_count,
                  i - 4, (long long)edit, (long long)paint, visible,
                  root->property("created").toInt() -
                      root->property("destroyed").toInt(),
                  model.reads() - readBefore, hash.constData());
    }
  }
  // Settle all one-shot requests before measuring idle scheduling.
  for (int i = 0; i < 3; ++i) {
    render();
    QCoreApplication::processEvents();
  }
  requests = changes = 0;
  QEventLoop idle;
  QTimer::singleShot(1000, &idle, &QEventLoop::quit);
  idle.exec();
  std::printf(
      "# idle_ms=1000 render_requests=%lld scene_changes=%lld\n",
      requests, changes);
  if (requests || changes)
    fail("Qt Quick did not settle");
  delete object;
  control.invalidate();
  return 0;
}
#include "main.moc"
