"""PDF Studio Windows -- Qt ribbon and page canvas."""
import sys, os
from pathlib import Path
from collections import OrderedDict
import pymupdf as pdf
from PySide6.QtCore import Qt, QPointF, QRectF, QSize, QSettings, QTimer
from PySide6.QtGui import QAction, QImage, QPixmap, QPainter, QColor, QPen, QIcon, QKeySequence
from PySide6.QtWidgets import (QApplication,QMainWindow,QWidget,QVBoxLayout,QHBoxLayout,QGridLayout,
    QPushButton,QToolButton,QLineEdit,QLabel,QComboBox,QScrollArea,QSplitter,QTabWidget,QTabBar,
    QListWidget,QListWidgetItem,QTreeWidget,QTreeWidgetItem,QFileDialog,QMessageBox,QInputDialog,
    QColorDialog,QDialog,QDialogButtonBox,QFormLayout,QSpinBox,QCheckBox,QTextEdit,QMenu,
    QSystemTrayIcon,QStyle,QSizePolicy,QListView)
from PySide6.QtPrintSupport import QPrinter,QPrintDialog
from document import Document,page_range,page_bounds

TOOLS={"select":"选择","highlight":"高亮","underline":"下划线","strikeOut":"删除线",
       "ink":"画笔","line":"直线","arrow":"箭头","square":"矩形","circle":"椭圆",
       "note":"便签","freeText":"文本","stamp":"图章","signature":"签名",
       "textEdit":"编辑文本","redact":"涂黑","eraser":"擦除"}
RIBBONS=[
    ("开始",["select","highlight","underline","strikeOut","ink","note","stamp","signature","eraser","undo","redo","clear"]),
    ("注释",["highlight","underline","strikeOut","ink","line","arrow","square","circle","note","freeText","stamp","signature","eraser","color","width"]),
    ("编辑",["textEdit","freeText","select","redact","applyRedactions","image","watermark","removeWatermark","headerFooter","ocrPage","color"]),
    ("视图",["zoomIn","zoomOut","fitWidth","fitPage","actual","single","continuous","twoUp","twoContinuous","sidebar","theme"]),
    ("页面",["rotateLeft","rotateRight","blank","duplicate","deletePage","extract","merge","split","exportImages","exportText","encrypt","info"]),
]
def resource(name):
    return Path(getattr(sys,"_MEIPASS",Path(__file__).parent))/name
def toolbar_icon(key):
    pm=QPixmap(24,24);pm.fill(Qt.transparent);p=QPainter(pm);p.setRenderHint(QPainter.Antialiasing)
    p.setPen(QPen(QColor("#343a44"),1.6,Qt.SolidLine,Qt.RoundCap,Qt.RoundJoin))
    def line(a,b,c,d):p.drawLine(a,b,c,d)
    def rect(x,y,w,h):p.drawRect(x,y,w,h)
    def circle(x,y,w,h):p.drawEllipse(x,y,w,h)
    if key=="select":
        line(5,3,5,20);line(5,3,17,14);line(17,14,11,14);line(11,14,14,20);line(14,20,11,21);line(11,21,8,15);line(8,15,5,20)
    elif key in ("highlight","ink","textEdit"):
        line(5,19,8,12);line(8,12,17,3);line(17,3,21,7);line(21,7,12,16);line(12,16,5,19);line(8,12,12,16)
        if key=="highlight":p.fillRect(3,20,18,2,QColor("#e6b626"))
        if key=="textEdit":rect(2,5,13,16)
    elif key in ("underline","strikeOut","freeText"):
        p.drawText(QRectF(2,2,20,18),Qt.AlignCenter,"T")
        if key=="underline":line(4,20,20,20)
        elif key=="strikeOut":line(3,11,21,11)
        else:rect(2,2,20,20)
    elif key in ("line","arrow"):
        line(4,20,20,4)
        if key=="arrow":line(12,4,20,4);line(20,4,20,12)
    elif key=="square":rect(4,4,16,16)
    elif key=="circle":circle(4,4,16,16)
    elif key in ("note","stamp"):
        rect(4,4,16,16)
        if key=="note":line(7,8,17,8);line(7,12,17,12);line(7,16,13,16)
        else:line(7,12,11,16);line(11,16,17,8)
    elif key=="signature":
        for a,b in [((3,17),(8,6)),((8,6),(9,16)),((9,16),(14,9)),((14,9),(15,17)),((15,17),(21,11))]:line(*a,*b)
        line(3,20,21,20)
    elif key=="redact":p.fillRect(4,6,16,12,QColor("#343a44"))
    elif key=="eraser":line(5,16,13,5);line(13,5,20,11);line(20,11,12,21);line(12,21,5,16);line(8,13,15,19)
    elif key in ("zoomIn","zoomOut","actual","ocrPage","find"):
        circle(3,3,13,13);line(15,15,21,21);line(6,9,13,9)
        if key=="zoomIn":line(9,6,9,13)
    elif key in ("single","continuous","twoUp","twoContinuous","sidebar","fitPage","fitWidth"):
        rect(4,3,16,18)
        if key in ("twoUp","twoContinuous","sidebar"):line(11,3,11,21)
        if key in ("continuous","twoContinuous"):line(4,12,20,12)
        if key=="fitWidth":line(5,12,19,12)
    elif key in ("open","save","saveAs"):
        if key=="open":line(3,7,10,7);line(10,7,12,10);line(12,10,21,10);line(21,10,18,20);line(18,20,3,20);line(3,20,3,7)
        else:rect(4,3,16,18);line(8,3,8,10);line(8,10,16,10);line(16,10,16,3);rect(8,15,8,6)
    elif key in ("undo","redo","rotateLeft","rotateRight"):
        reverse=key in ("redo","rotateRight");p.drawArc(QRectF(5,5,15,15),45*16,280*16)
        if reverse:line(20,4,20,12);line(20,12,12,12)
        else:line(4,4,4,12);line(4,12,12,12)
    elif key in ("clear","deletePage","deleteAnnot"):
        line(4,6,20,6);line(8,6,8,3);line(8,3,16,3);line(16,3,16,6);rect(6,6,12,15);line(10,9,10,18);line(14,9,14,18)
    elif key in ("theme",):
        p.drawArc(QRectF(4,3,16,18),65*16,230*16);p.drawArc(QRectF(10,2,10,15),-70*16,200*16)
    elif key in ("encrypt","applyRedactions"):
        rect(5,10,14,11);p.drawArc(QRectF(8,3,8,12),0,180*16);line(12,13,12,17)
    elif key in ("image","exportImages"):
        rect(3,4,18,16);circle(6,7,4,4);line(4,17,10,11);line(10,11,16,18)
    elif key in ("findNext","findPrev"):
        if key=="findNext":line(6,8,12,15);line(12,15,18,8)
        else:line(6,15,12,8);line(12,8,18,15)
    else:
        rect(5,3,14,18);line(8,8,16,8);line(8,12,16,12);line(8,16,14,16)
        if key in ("blank","duplicate","merge"):line(20,15,20,22);line(16,18,23,18)
    p.end();return QIcon(pm)
def qimage(pix):
    return QImage(pix.samples,pix.width,pix.height,pix.stride,QImage.Format_RGB888).copy()
def pdf_color(c): return c.redF(),c.greenF(),c.blueF()
def dialog_form(parent,title,fields):
    dlg=QDialog(parent); dlg.setWindowTitle(title); layout=QFormLayout(dlg); controls={}
    for key,label,value in fields:
        if isinstance(value,bool):
            w=QCheckBox(); w.setChecked(value)
        elif isinstance(value,int):
            w=QSpinBox(); w.setRange(-360,9999); w.setValue(value)
        else:
            w=QLineEdit(str(value))
            if "密码" in label: w.setEchoMode(QLineEdit.Password)
        layout.addRow(label,w); controls[key]=w
    buttons=QDialogButtonBox(QDialogButtonBox.Ok|QDialogButtonBox.Cancel)
    buttons.accepted.connect(dlg.accept); buttons.rejected.connect(dlg.reject); layout.addRow(buttons)
    if dlg.exec()!=QDialog.Accepted:return None
    return {k:(w.isChecked() if isinstance(w,QCheckBox) else w.value() if isinstance(w,QSpinBox) else w.text()) for k,w in controls.items()}

class SignaturePad(QWidget):
    def __init__(self):
        super().__init__(); self.setMinimumSize(430,150); self.strokes=[]; self.active=False
    def mousePressEvent(self,e):
        if e.button()==Qt.LeftButton: self.strokes.append([e.position()]); self.active=True; self.update()
    def mouseMoveEvent(self,e):
        if self.active:self.strokes[-1].append(e.position()); self.update()
    def mouseReleaseEvent(self,e):self.active=False
    def paintEvent(self,e):
        p=QPainter(self);p.fillRect(self.rect(),Qt.white); p.setRenderHint(QPainter.Antialiasing);p.setPen(QPen(Qt.black,3))
        for stroke in self.strokes:
            for a,b in zip(stroke,stroke[1:]):p.drawLine(a,b)
    def image(self):
        im=QImage(self.size(),QImage.Format_ARGB32);im.fill(Qt.transparent)
        p=QPainter(im);p.setRenderHint(QPainter.Antialiasing);p.setPen(QPen(Qt.black,3))
        for stroke in self.strokes:
            for a,b in zip(stroke,stroke[1:]):p.drawLine(a,b)
        p.end();return im

class PageCanvas(QWidget):
    def __init__(self,window,index):
        super().__init__();self.win=window;self.index=index;self.start=None;self.points=[];self.last=None;self.hit=None
        self.setMouseTracking(True)
        r=self.page.rect;self.setFixedSize(max(1,round(r.width*window.zoom)),max(1,round(r.height*window.zoom)))
    @property
    def page(self):return self.win.model.doc[self.index]
    def to_pdf(self,pos):
        return pdf.Point(pos.x()/self.win.zoom,pos.y()/self.win.zoom)*self.page.derotation_matrix
    def to_screen(self,rect):
        r=pdf.Rect(rect)*self.page.rotation_matrix
        return QRectF(r.x0*self.win.zoom,r.y0*self.win.zoom,r.width*self.win.zoom,r.height*self.win.zoom)
    def paintEvent(self,e):
        p=QPainter(self);p.drawImage(self.rect(),self.win.page_image(self.index));p.setRenderHint(QPainter.Antialiasing)
        for i,r in self.win.matches:
            if i==self.index:p.fillRect(self.to_screen(r),QColor(255,170,0,80))
        if self.win.selection and self.win.selection[0]==self.index:p.fillRect(self.to_screen(self.win.selection[1]),QColor(26,100,210,75))
        if self.start and self.last:
            p.setPen(QPen(self.win.color,max(1,self.win.width*self.win.zoom)))
            if self.win.tool=="ink":
                for a,b in zip(self.points,self.points[1:]):p.drawLine(a,b)
            elif self.win.tool in ("line","arrow"):p.drawLine(self.start,self.last)
            elif self.win.tool=="circle":p.drawEllipse(QRectF(self.start,self.last).normalized())
            else:p.drawRect(QRectF(self.start,self.last).normalized())
        p.end()
    def mousePressEvent(self,e):
        if e.button()!=Qt.LeftButton:return
        self.win.current=self.index;self.win.update_status();self.start=self.last=e.position();self.points=[self.start]
        self.hit=None
        if self.win.tool in ("select","eraser"):
            pt=self.to_pdf(self.start)
            for a in self.page.annots() or []:
                if a.rect.contains(pt):self.hit=a.xref;break
    def mouseMoveEvent(self,e):
        if self.start is None:return
        self.last=e.position();self.points.append(self.last);self.update()
    def mouseReleaseEvent(self,e):
        if self.start is None:return
        first,last=self.start,e.position();raw=list(self.points)+[last];self.start=self.last=None
        p1,p2=self.to_pdf(first),self.to_pdf(last);r=pdf.Rect(p1,p2);r.normalize()
        if r.width<1 or r.height<1:r=pdf.Rect(p1.x,p1.y,p1.x+1,p1.y+1)
        self.update()
        self.win.run(lambda:self.win.gesture(self.index,r,[self.to_pdf(x) for x in raw],self.hit))
    def mouseDoubleClickEvent(self,e):
        point=self.to_pdf(e.position())
        for a in self.page.annots() or []:
            if a.rect.contains(point) and a.type[1] in ("Text","FreeText"):
                self.start=None
                xref=a.xref
                self.win.run(lambda:self.win.edit_existing(self.index,xref))
                return
    def contextMenuEvent(self,e):
        m=QMenu(self)
        for label,fn in [("复制选中文本",self.win.copy_selection),("高亮",lambda:self.win.annotate_selection("highlight")),
                         ("编辑选中文本",lambda:self.win.annotate_selection("textEdit")),("删除选中标注",self.win.delete_selected),
                         ("添加便签",lambda:self.win.gesture(self.index,pdf.Rect(self.to_pdf(e.pos()),self.to_pdf(e.pos())+pdf.Point(2,2)),[],None,"note")),
                         ("OCR识别当前页",lambda:self.win.ocr(False)),("向右旋转",lambda:self.win.mutate(lambda:self.win.model.rotate(self.index,90))),
                         ("插入空白页",lambda:self.win.mutate(lambda:self.win.model.insert_blank(self.index)))]:
            action=m.addAction(label);action.triggered.connect(lambda checked=False,f=fn:self.win.run(f))
        m.exec(e.globalPos())

class ThumbnailList(QListWidget):
    def __init__(self,window):
        super().__init__();self.win=window
        self.setDragDropMode(QListWidget.InternalMove)
    def dropEvent(self,event):
        item=self.currentItem();source=self.row(item) if item else -1
        super().dropEvent(event)
        target=self.row(item) if item else -1
        if source>=0 and target>=0 and source!=target:
            self.win.run(lambda:self.win.mutate(lambda:self.win.model.move_page(source,target)))

class MainWindow(QMainWindow):
    def __init__(self):
        super().__init__();self.model=Document();self.current=0;self.zoom=1.0;self.mode="continuous"
        self.theme="light";self.tool="select";self.color=QColor("#f8c92e");self.width=2;self.matches=[];self.match_index=-1
        self.cache=OrderedDict();self.selection=None;self.selected_annot=None;self.pages={};self.refreshing=False
        self.settings=QSettings("PDF Studio","PDF Studio Windows");self.recent=list(self.settings.value("recent",[]) or [])
        self.setWindowTitle("PDF Studio");self.resize(1320,840);self.setMinimumSize(860,580)
        if resource("AppIcon.png").exists():self.setWindowIcon(QIcon(str(resource("AppIcon.png"))))
        self.actions={};self.create_actions();self.setup_ui();self.setup_menus();self.setup_tray();self.refresh()
        self.setAcceptDrops(True)
    def run(self,fn):
        try:return fn()
        except Exception as e:QMessageBox.warning(self,"PDF Studio",str(e));return None
    def require(self):
        if self.model.doc is None:raise ValueError("请先打开 PDF")
    def make_action(self,key,label,fn,shortcut=None):
        a=QAction(toolbar_icon(key),label,self);a.setToolTip(label);a.triggered.connect(lambda checked=False:self.run(fn))
        if shortcut:a.setShortcut(QKeySequence(shortcut));self.addAction(a)
        self.actions[key]=a
    def create_actions(self):
        entries={
            "open":("打开",self.open_file,"Ctrl+O"),"save":("保存",lambda:self.save(False),"Ctrl+S"),
            "saveAs":("另存为",lambda:self.save(True),"Ctrl+Shift+S"),"print":("打印",self.print_pdf,"Ctrl+P"),
            "undo":("撤回",lambda:self.history(False),"Ctrl+Z"),"redo":("下一步",lambda:self.history(True),"Ctrl+Shift+Z"),
            "clear":("清页",self.clear_page,None),"applyRedactions":("应用密文",self.redact,None),
            "image":("插入图片",self.insert_image,None),"watermark":("水印",self.watermark,None),
            "removeWatermark":("去水印",lambda:self.mutate(self.model.remove_watermark),None),
            "headerFooter":("页眉页脚",self.header_footer,None),"ocrPage":("OCR识别",lambda:self.ocr(False),None),
            "zoomIn":("放大",lambda:self.set_zoom(self.zoom*1.2),"Ctrl++"),"zoomOut":("缩小",lambda:self.set_zoom(self.zoom/1.2),"Ctrl+-"),
            "fitWidth":("适宽",lambda:self.fit(True),None),"fitPage":("适页",lambda:self.fit(False),None),
            "actual":("100%",lambda:self.set_zoom(1),"Ctrl+0"),"single":("单页",lambda:self.set_mode("single"),None),
            "continuous":("连续",lambda:self.set_mode("continuous"),None),"twoUp":("双页",lambda:self.set_mode("twoUp"),None),
            "twoContinuous":("双页连续",lambda:self.set_mode("twoContinuous"),None),
            "sidebar":("侧栏",lambda:self.sidebar.setVisible(not self.sidebar.isVisible()),None),"theme":("主题",self.cycle_theme,"Ctrl+D"),
            "rotateLeft":("左旋",lambda:self.mutate(lambda:self.model.rotate(self.current,-90)),"Ctrl+Shift+R"),
            "rotateRight":("右旋",lambda:self.mutate(lambda:self.model.rotate(self.current,90)),"Ctrl+R"),
            "blank":("空白页",lambda:self.mutate(lambda:self.model.insert_blank(self.current)),None),
            "duplicate":("复制页",lambda:self.mutate(lambda:self.model.duplicate(self.current)),None),
            "deletePage":("删除页",self.delete_page,None),"extract":("提取页",self.extract,None),"merge":("合并PDF",self.merge,None),
            "split":("拆分PDF",self.split,None),"exportImages":("导图片",self.export_images,None),
            "exportText":("导文本",self.export_text,None),"encrypt":("加密",self.encrypt,None),"info":("属性",self.info,"Ctrl+I"),
            "copy":("复制",self.copy_selection,"Ctrl+C"),"find":("查找",lambda:self.search.setFocus(),"Ctrl+F"),
            "findNext":("下一个",lambda:self.next_match(1),"Ctrl+G"),"findPrev":("上一个",lambda:self.next_match(-1),"Ctrl+Shift+G"),
            "deleteAnnot":("删除标注",self.delete_selected,"Delete"),"selectAll":("全选",self.select_all,"Ctrl+A"),
        }
        for key,(label,fn,shortcut) in entries.items():self.make_action(key,label,fn,shortcut)
    def button(self,key,style=Qt.ToolButtonTextUnderIcon):
        b=QToolButton();b.setDefaultAction(self.actions[key]);b.setToolButtonStyle(style)
        b.setIconSize(QSize(18,18));b.setAutoRaise(True)
        return b
    def setup_ui(self):
        central=QWidget();self.setCentralWidget(central);outer=QVBoxLayout(central);outer.setContentsMargins(0,0,0,0);outer.setSpacing(0)
        self.ribbon=QWidget();self.ribbon.setObjectName("ribbon");outer.addWidget(self.ribbon)
        rb=QVBoxLayout(self.ribbon);rb.setContentsMargins(10,3,10,4);rb.setSpacing(3)
        top=QHBoxLayout();rb.addLayout(top)
        for key in ("open","save","saveAs"):top.addWidget(self.button(key,Qt.ToolButtonIconOnly))
        for key in ("undo","redo"):top.addWidget(self.button(key,Qt.ToolButtonTextBesideIcon))
        self.tabs=QTabBar();self.tabs.setExpanding(False)
        for label,_ in RIBBONS:self.tabs.addTab(label)
        self.tabs.currentChanged.connect(self.rebuild_ribbon);top.addWidget(self.tabs);top.addStretch()
        self.search=QLineEdit();self.search.setPlaceholderText("搜索文本… (Ctrl+F)");self.search.setMaximumWidth(210)
        self.search.textChanged.connect(lambda _:self.run(self.search_changed));self.search.returnPressed.connect(lambda:self.run(lambda:self.next_match(1)));top.addWidget(self.search)
        self.tool_scroll=QScrollArea();self.tool_scroll.setFrameShape(QScrollArea.NoFrame);self.tool_scroll.setWidgetResizable(True);self.tool_scroll.setFixedHeight(47)
        self.tool_row=QWidget();self.tool_layout=QHBoxLayout(self.tool_row);self.tool_layout.setContentsMargins(0,0,0,0)
        self.tool_scroll.setWidget(self.tool_row);rb.addWidget(self.tool_scroll);self.rebuild_ribbon(0)
        self.splitter=QSplitter();outer.addWidget(self.splitter,1)
        self.sidebar=QTabWidget();self.sidebar.setMinimumWidth(150);self.splitter.addWidget(self.sidebar)
        self.thumbs=ThumbnailList(self);self.thumbs.setIconSize(QSize(120,156));self.thumbs.setViewMode(QListView.IconMode);self.thumbs.setFlow(QListView.TopToBottom);self.thumbs.setWrapping(False);self.thumbs.setResizeMode(QListView.Adjust);self.thumbs.setGridSize(QSize(210,184));self.thumbs.currentRowChanged.connect(lambda r:not self.refreshing and r>=0 and self.goto(r))
        self.sidebar.addTab(self.thumbs,"缩略图")
        bm=QWidget();bv=QVBoxLayout(bm);bl=QHBoxLayout();bv.addLayout(bl)
        add=QPushButton("＋ 添加书签");delete=QPushButton("删除选中");bl.addWidget(add);bl.addWidget(delete)
        add.clicked.connect(lambda:self.run(self.add_bookmark));delete.clicked.connect(lambda:self.run(self.delete_bookmark))
        self.bookmarks=QTreeWidget();self.bookmarks.setHeaderHidden(True);self.bookmarks.itemClicked.connect(lambda item,c:self.goto(item.data(0,Qt.UserRole)[1]));bv.addWidget(self.bookmarks)
        self.sidebar.addTab(bm,"书签")
        at=QWidget();av=QVBoxLayout(at);fl=QHBoxLayout();av.addLayout(fl);self.filter=QComboBox()
        for x in ["全部标注","高亮","下划线","删除线","画笔","直线/箭头","图形","便签","文本框","图章"]:self.filter.addItem(x)
        self.filter.currentIndexChanged.connect(lambda _:self.update_annotations());fl.addWidget(self.filter);ex=QPushButton("导出");ex.clicked.connect(lambda:self.run(self.export_annotations));fl.addWidget(ex)
        self.annotations=QListWidget();self.annotations.itemClicked.connect(self.annotation_clicked);av.addWidget(self.annotations);del_a=QPushButton("删除选中");del_a.clicked.connect(lambda:self.run(self.delete_selected));av.addWidget(del_a);self.sidebar.addTab(at,"标注")
        self.scroll=QScrollArea();self.scroll.setWidgetResizable(True);self.scroll.verticalScrollBar().valueChanged.connect(self.scroll_changed)
        self.splitter.addWidget(self.scroll);self.splitter.setSizes([240,1080]);self.splitter.setStretchFactor(1,1)
        bottom=QWidget();bottom.setObjectName("status");bottom.setFixedHeight(28);outer.addWidget(bottom)
        st=QHBoxLayout(bottom);st.setContentsMargins(12,0,12,0);st.addWidget(QLabel("第"))
        self.page_field=QLineEdit("0");self.page_field.setAlignment(Qt.AlignCenter);self.page_field.setFixedWidth(48);self.page_field.returnPressed.connect(lambda:self.run(lambda:self.goto(int(self.page_field.text())-1)));st.addWidget(self.page_field)
        self.total=QLabel("/ 0 页");st.addWidget(self.total)
        for text,fn in [("‹",lambda:self.goto(self.current-1)),("›",lambda:self.goto(self.current+1))]:
            b=QPushButton(text);b.setFixedWidth(28);b.clicked.connect(lambda c=False,f=fn:self.run(f));st.addWidget(b)
        st.addStretch();self.search_count=QLabel("");st.addWidget(self.search_count);self.find_prev_button=self.button("findPrev",Qt.ToolButtonIconOnly);self.find_next_button=self.button("findNext",Qt.ToolButtonIconOnly);st.addWidget(self.find_prev_button);st.addWidget(self.find_next_button);st.addWidget(self.button("zoomOut",Qt.ToolButtonIconOnly));self.zoom_label=QLabel("100%");st.addWidget(self.zoom_label);st.addWidget(self.button("zoomIn",Qt.ToolButtonIconOnly))
        self.update_theme()
    def rebuild_ribbon(self,index):
        while self.tool_layout.count():
            item=self.tool_layout.takeAt(0)
            if item.widget():item.widget().deleteLater()
        self.tool_buttons={}
        for key in RIBBONS[index][1]:
            if key in TOOLS:
                b=QToolButton();b.setText(TOOLS[key]);b.setToolTip(TOOLS[key]);b.setIcon(toolbar_icon(key));b.setIconSize(QSize(18,18));b.setToolButtonStyle(Qt.ToolButtonTextUnderIcon);b.setAutoRaise(True);b.setCheckable(True);b.setChecked(self.tool==key);b.clicked.connect(lambda checked=False,k=key:self.set_tool(k));self.tool_buttons[key]=b
            elif key=="color":
                b=QPushButton("颜色");b.clicked.connect(self.choose_color)
            elif key=="width":
                b=QComboBox();b.addItems(["1","2","3","5","8"]);b.setCurrentText(str(self.width));b.currentTextChanged.connect(lambda s:setattr(self,"width",int(s)))
            else:b=self.button(key)
            self.tool_layout.addWidget(b)
        self.tool_layout.addStretch()
    def setup_menus(self):
        groups=[("文件",["open","save","saveAs","exportImages","exportText","encrypt","info","print"]),("编辑",["undo","redo","copy","selectAll","find","findNext","findPrev"]),("页面",["rotateRight","rotateLeft","blank","duplicate","deletePage","extract","merge","split","watermark","removeWatermark","headerFooter","ocrPage"]),("视图",["zoomIn","zoomOut","actual","fitWidth","fitPage","single","continuous","twoUp","twoContinuous","sidebar","theme"])]
        for name,keys in groups:
            menu=self.menuBar().addMenu(name)
            for k in keys:menu.addAction(self.actions[k])
            if name=="页面":menu.addAction("OCR 识别全文",lambda:self.run(lambda:self.ocr(True)))
        help_menu=self.menuBar().addMenu("帮助");help_menu.addAction("关于 PDF Studio",lambda:QMessageBox.about(self,"PDF Studio","PDF Studio Windows\n本地 PDF 编辑器"))
    def setup_tray(self):
        if not QSystemTrayIcon.isSystemTrayAvailable():return
        icon=self.windowIcon() if not self.windowIcon().isNull() else self.style().standardIcon(QStyle.SP_FileIcon)
        self.tray=QSystemTrayIcon(icon,self);self.tray.setToolTip("PDF Studio — 快速打开 PDF")
        m=QMenu();m.addAction("打开 PDF…",lambda:self.run(self.open_file));r=m.addMenu("最近打开")
        r.aboutToShow.connect(lambda:self.recent_menu(r));m.addAction("显示窗口",self.showNormal);m.addAction("退出",lambda:self.close())
        self.tray.setContextMenu(m);self.tray.activated.connect(lambda _:self.showNormal());self.tray.show()
    def recent_menu(self,m):
        m.clear()
        for path in self.recent:m.addAction(Path(path).name,lambda checked=False,p=path:self.run(lambda:self.open_path(p)))
        m.addAction("清空最近记录",lambda:(self.recent.clear(),self.settings.setValue("recent",[])))
    def set_tool(self,key):
        self.tool=key
        for k,b in self.tool_buttons.items():b.setChecked(k==key)
        if self.selection and key in ("highlight","underline","strikeOut","textEdit"):
            self.run(lambda:self.annotate_selection(key))
    def choose_color(self):
        col=QColorDialog.getColor(self.color,self)
        if col.isValid():self.color=col
    def set_mode(self,mode):
        self.mode=mode;self.rebuild_pages()
    def set_zoom(self,zoom):
        self.require();self.zoom=min(6,max(.15,zoom));self.cache.clear();self.rebuild_pages();self.update_status()
    def fit(self,width):
        self.require();p=self.model.doc[self.current];num=2 if self.mode in ("twoUp","twoContinuous") else 1
        factor=(self.scroll.viewport().width()-40)/max(1,p.rect.width*num)
        if not width:factor=min(factor,(self.scroll.viewport().height()-40)/p.rect.height)
        self.set_zoom(factor)
    def update_theme(self):
        colors=dict(light=("#f7f7f7","#c7c7c7","#222"),sepia=("#f7f4ed","#ede3cc","#332a20"),dark=("#333333","#292929","#eeeeee"))
        a,b,c=colors[self.theme];self.setStyleSheet(f"QMainWindow,QWidget#ribbon,QWidget#status{{background:{a};color:{c}}} QScrollArea{{background:{b}}} QToolButton:checked{{background:#edf5ff;border:1px solid #1a66d1;color:#1a66d1}} QToolButton{{padding:3px;min-height:22px;border:1px solid transparent;border-radius:4px}} QToolButton:hover{{background:#e7edf6}} QListWidget::item:selected{{background:#e4f0ff;color:#1a66d1;border:1px solid #1a66d1}} QTabBar::tab:selected{{color:#1a66d1;border-bottom:2px solid #1a66d1}}")
        if hasattr(self,"page_container"):self.page_container.setStyleSheet(f"background:{b}")
    def cycle_theme(self):self.theme={"light":"sepia","sepia":"dark","dark":"light"}[self.theme];self.update_theme()
    def page_image(self,i):
        key=(i,round(self.zoom,4))
        if key in self.cache:self.cache.move_to_end(key);return self.cache[key]
        pix=self.model.doc[i].get_pixmap(matrix=pdf.Matrix(self.zoom,self.zoom),alpha=False)
        im=qimage(pix);self.cache[key]=im
        while len(self.cache)>8:self.cache.popitem(last=False)
        return im
    def rebuild_pages(self):
        self.refreshing=True;self.pages={}
        self.page_container=QWidget();grid=QGridLayout(self.page_container);grid.setContentsMargins(18,18,18,18);grid.setSpacing(16);grid.setAlignment(Qt.AlignHCenter|Qt.AlignTop)
        if self.model.doc is None:
            l=QLabel("拖入 PDF 或点击打开");l.setAlignment(Qt.AlignCenter);grid.addWidget(l,0,0)
        else:
            n=len(self.model.doc);self.current=min(n-1,max(0,self.current))
            cols=2 if self.mode in ("twoUp","twoContinuous") else 1
            indices=list(range(n)) if self.mode in ("continuous","twoContinuous") else list(range(self.current,min(n,self.current+cols)))
            for pos,i in enumerate(indices):
                w=PageCanvas(self,i);self.pages[i]=w;grid.addWidget(w,pos//cols,pos%cols,Qt.AlignTop|Qt.AlignHCenter)
        self.scroll.setWidget(self.page_container);self.update_theme();self.refreshing=False
        if self.current in self.pages:
            QTimer.singleShot(0,lambda:self.scroll.ensureWidgetVisible(self.pages.get(self.current)) if self.current in self.pages else None)
    def update_sidebar(self):
        self.refreshing=True;self.thumbs.clear();self.bookmarks.clear()
        if self.model.doc:
            for i,p in enumerate(self.model.doc):
                item=QListWidgetItem(str(i+1));item.setTextAlignment(Qt.AlignHCenter);item.setSizeHint(QSize(208,181))
                # Low resolution thumbnails, independent of main zoom.
                if i<1000:item.setIcon(QIcon(QPixmap.fromImage(qimage(p.get_pixmap(matrix=pdf.Matrix(.16,.16))))))
                self.thumbs.addItem(item)
            self.thumbs.setCurrentRow(self.current)
            stack=[]
            for idx,(level,title,page) in enumerate(self.model.doc.get_toc()):
                item=QTreeWidgetItem([title]);item.setData(0,Qt.UserRole,(idx,page-1))
                stack=stack[:level-1]
                if stack:stack[-1].addChild(item)
                else:self.bookmarks.addTopLevelItem(item)
                stack.append(item)
            self.bookmarks.expandAll()
        self.refreshing=False;self.update_annotations()
    def update_annotations(self):
        self.annotations.clear()
        if not self.model.doc:return
        type_filter={1:{"Highlight"},2:{"Underline"},3:{"StrikeOut"},4:{"Ink"},5:{"Line"},6:{"Square","Circle"},7:{"Text"},8:{"FreeText"},9:{"Stamp"}}
        group=type_filter.get(self.filter.currentIndex())
        for i,xref,kind,info,r in self.model.annotations():
            if group and kind not in group and not (self.filter.currentIndex()==9 and info.get("subject")=="PDF Studio Stamp"):continue
            item=QListWidgetItem(f"第 {i+1} 页 · {kind}\n{info.get('content','')[:75]}");item.setData(Qt.UserRole,(i,xref));self.annotations.addItem(item)
    def update_status(self):
        n=len(self.model.doc) if self.model.doc else 0
        if not self.page_field.hasFocus():self.page_field.setText(str(self.current+1 if n else 0))
        self.total.setText(f"/ {n} 页");self.zoom_label.setText(f"{round(self.zoom*100)}%")
        self.search_count.setText(f"{self.match_index+1}/{len(self.matches)}" if self.matches else "")
        self.find_prev_button.setVisible(bool(self.matches));self.find_next_button.setVisible(bool(self.matches))
        self.actions["undo"].setEnabled(bool(self.model.undo));self.actions["redo"].setEnabled(bool(self.model.redo))
        if n:self.setWindowTitle(f"{self.model.path.name if self.model.path else '未命名'}{' *' if self.model.dirty else ''} — PDF Studio")
    def refresh(self,keep_search=True):
        self.cache.clear();self.rebuild_pages();self.update_sidebar()
        if keep_search and self.search.text():self.search_changed(navigate=False)
        self.update_status()
    def mutate(self,fn):
        self.require();result=fn();self.selection=None;self.selected_annot=None;self.refresh();return result
    def goto(self,i):
        if not self.model.doc:return
        self.current=max(0,min(len(self.model.doc)-1,i))
        if self.current not in self.pages:self.rebuild_pages()
        elif self.mode in ("single","twoUp") and next(iter(self.pages))!=self.current:self.rebuild_pages()
        if self.current in self.pages:self.scroll.ensureWidgetVisible(self.pages[self.current],0,0)
        self.refreshing=True;self.thumbs.setCurrentRow(self.current);self.refreshing=False;self.update_status()
    def scroll_changed(self,_):
        if self.refreshing or self.mode not in ("continuous","twoContinuous") or not self.pages:return
        middle=self.scroll.verticalScrollBar().value()+self.scroll.viewport().height()/2
        i=min(self.pages,key=lambda k:abs(self.pages[k].y()+self.pages[k].height()/2-middle))
        if i!=self.current:
            self.current=i;self.refreshing=True;self.thumbs.setCurrentRow(i);self.refreshing=False;self.update_status()
    def history(self,redo):
        self.require()
        if self.model.restore(redo):self.selection=None;self.selected_annot=None;self.refresh()
    def confirm_discard(self):
        if not self.model.dirty:return True
        ans=QMessageBox.question(self,"未保存的修改","是否保存当前修改？",QMessageBox.Save|QMessageBox.Discard|QMessageBox.Cancel,QMessageBox.Save)
        if ans==QMessageBox.Save:
            self.save(False);return not self.model.dirty
        return ans==QMessageBox.Discard
    def open_path(self,path):
        if not self.confirm_discard():return
        try:self.model.open(path)
        except PermissionError:
            pwd,ok=QInputDialog.getText(self,"解锁 PDF","打开密码",QLineEdit.Password)
            if not ok:return
            self.model.open(path,pwd)
        self.current=0;self.selection=None;self.selected_annot=None;self.matches=[];self.match_index=-1
        self.recent=[str(path)]+[x for x in self.recent if x!=str(path)][:9];self.settings.setValue("recent",self.recent)
        self.refresh();self.fit(False)
    def open_file(self):
        path,_=QFileDialog.getOpenFileName(self,"打开 PDF","","PDF (*.pdf)")
        if path:self.open_path(path)
    def save(self,as_new):
        self.require();path=str(self.model.path or "")
        if as_new or not path:path,_=QFileDialog.getSaveFileName(self,"另存为 PDF",path,"PDF (*.pdf)")
        if path:self.model.save(path);self.update_status()
    def encrypt(self):
        self.require();data=dialog_form(self,"加密保护并另存",[("user","打开密码",""),("owner","权限密码","")])
        if data is None:return
        if not data["user"] and not data["owner"]:raise ValueError("至少需要一个密码")
        path,_=QFileDialog.getSaveFileName(self,"保存加密 PDF","","PDF (*.pdf)")
        if path:self.model.save(path,data["user"],data["owner"]);self.update_status()
    def print_pdf(self):
        self.require();printer=QPrinter(QPrinter.HighResolution);dlg=QPrintDialog(printer,self)
        if dlg.exec()!=QDialog.Accepted:return
        p=QPainter(printer)
        try:
            for i,page in enumerate(self.model.doc):
                if i:printer.newPage()
                image=qimage(page.get_pixmap(dpi=150,alpha=False));rect=printer.pageRect(QPrinter.DevicePixel)
                scale=min(rect.width()/image.width(),rect.height()/image.height())
                p.drawImage(QRectF(rect.x(),rect.y(),image.width()*scale,image.height()*scale),image)
        finally:p.end()
    def search_changed(self,navigate=True):
        self.matches=[];self.match_index=-1;query=self.search.text().strip()
        if self.model.doc and query:
            for i,p in enumerate(self.model.doc):
                for r in p.search_for(query):self.matches.append((i,r))
            if self.matches:self.match_index=0
        if navigate and self.matches:self.goto(self.matches[0][0])
        for p in self.pages.values():p.update()
        self.update_status()
    def next_match(self,direction):
        if not self.matches:return
        self.match_index=(self.match_index+direction)%len(self.matches);self.goto(self.matches[self.match_index][0])
    def select_all(self):self.require();self.selection=(self.current,page_bounds(self.model.doc[self.current]));self.pages[self.current].update()
    def copy_selection(self):
        self.require()
        if self.selection:
            i,r=self.selection;QApplication.clipboard().setText(self.model.doc[i].get_textbox(r))
    def annotate_selection(self,tool):
        if self.selection:self.gesture(*self.selection,[],None,tool)
    def gesture(self,index,rect,points,hit,tool=None):
        self.require();tool=tool or self.tool;self.current=index
        if tool=="select":
            self.selection=(index,rect);self.selected_annot=(index,hit) if hit else None
            if hit and rect.width+rect.height>6 and len(points)>1:
                dx=points[-1].x-points[0].x;dy=points[-1].y-points[0].y
                self.mutate(lambda:self.model.move_annotation(index,hit,dx,dy))
            return
        if tool=="eraser":
            if hit:self.mutate(lambda:self.model.delete_annotation(index,hit))
            return
        p=self.model.doc[index];text="";size=14;col=pdf_color(self.color)
        if tool in ("freeText","stamp","signature","note") and (rect.width<15 or rect.height<12):
            w,h=(120,36) if tool=="stamp" else (150,50)
            rect=pdf.Rect(rect.x0,rect.y0,rect.x0+w,rect.y0+h)&page_bounds(p)
        if tool in ("note","freeText"):
            text,ok=QInputDialog.getMultiLineText(self,TOOLS[tool],"内容","备注" if tool=="note" else "")
            if not ok or not text:return
        if tool=="stamp":
            text,ok=QInputDialog.getItem(self,"图章","图章样式",["已批准","机密","草稿","已审阅","紧急","作废","自定义"],0,False)
            if not ok:return
            preset={"已批准":(0.12,0.58,0.28),"机密":(.82,.14,.14),"草稿":(.42,.46,.52),"已审阅":(.10,.40,.82),"紧急":(.88,.38,.05),"作废":(.55,.10,.18)}
            if text in preset:col=preset[text]
            if text=="自定义":
                text,ok=QInputDialog.getText(self,"图章","自定义内容")
                if not ok or not text:return
        if tool=="signature":
            dlg=QDialog(self);dlg.setWindowTitle("手写签名");lay=QVBoxLayout(dlg);pad=SignaturePad();lay.addWidget(pad)
            clear=QPushButton("清空");clear.clicked.connect(lambda:(pad.strokes.clear(),pad.update()));lay.addWidget(clear)
            box=QDialogButtonBox(QDialogButtonBox.Ok|QDialogButtonBox.Cancel);box.accepted.connect(dlg.accept);box.rejected.connect(dlg.reject);lay.addWidget(box)
            if dlg.exec()!=QDialog.Accepted or not pad.strokes:return
            from PySide6.QtCore import QBuffer,QByteArray,QIODevice
            arr=QByteArray();buf=QBuffer(arr);buf.open(QIODevice.WriteOnly);pad.image().save(buf,"PNG");buf.close()
            self.mutate(lambda:self.model.image_annotation(index,rect,bytes(arr),"签名"));return
        if tool=="textEdit":
            original=p.get_textbox(rect)
            if not original.strip():raise ValueError("请选择原有文字")
            data=dialog_form(self,"编辑文本",[("text","内容",original),("size","字号（0 为原字号）",0)])
            if data is None:return
            self.mutate(lambda:self.model.replace_text(index,rect,data["text"],size=data["size"] or None));return
        self.mutate(lambda:self.model.annotate(index,tool,rect,points,col,self.width,text,size))
    def edit_existing(self,index,xref):
        self.require()
        annot=self.model.doc[index].load_annot(xref)
        data=dialog_form(self,"编辑标注",[("text","内容",annot.info.get("content","")),("size","字号（0 保持原字号）",0)])
        if data:self.mutate(lambda:self.model.edit_annotation(index,xref,data["text"],data["size"]))
    def delete_selected(self):
        if self.selected_annot:
            i,x=self.selected_annot;self.mutate(lambda:self.model.delete_annotation(i,x))
    def annotation_clicked(self,item):
        self.selected_annot=item.data(Qt.UserRole);self.goto(self.selected_annot[0])
    def clear_page(self):
        self.require()
        if QMessageBox.question(self,"清页","清除当前页所有标注？")==QMessageBox.Yes:self.mutate(lambda:self.model.clear_annotations(self.current))
    def redact(self):
        self.require()
        if QMessageBox.warning(self,"永久密文","应用后，将删除被遮挡的底层内容。确认应用？",QMessageBox.Yes|QMessageBox.No)==QMessageBox.Yes:self.mutate(self.model.apply_redactions)
    def insert_image(self):
        self.require();path,_=QFileDialog.getOpenFileName(self,"插入图片","","Images (*.png *.jpg *.jpeg *.bmp)")
        if path:
            p=self.model.doc[self.current];r=self.selection[1] if self.selection and self.selection[0]==self.current else pdf.Rect(p.rect.width*.25,p.rect.height*.25,p.rect.width*.75,p.rect.height*.75)
            self.mutate(lambda:self.model.insert_image(self.current,r,path))
    def pages_for(self,text):
        if not text.strip():return None
        indices=page_range(text,len(self.model.doc))
        if not indices:raise ValueError("没有有效页码")
        return indices
    def watermark(self):
        self.require();d=dialog_form(self,"水印",[("text","内容","机密"),("size","字号",48),("opacity","不透明度 %",22),("angle","旋转角度",-35),("pages","页码（留空全部）","")])
        if d:self.mutate(lambda:self.model.watermark(d["text"],d["size"],max(0,min(100,d["opacity"]))/100,d["angle"],self.pages_for(d["pages"])))
    def header_footer(self):
        self.require();d=dialog_form(self,"页眉 / 页脚 / 页码",[("header","页眉",""),("footer","页脚",""),("size","字号",10),("number","自动添加页码（第 X / Y 页）",True),("pages","页码范围（留空全部）","")])
        if d:self.mutate(lambda:self.model.header_footer(d["header"],d["footer"],d["number"],self.pages_for(d["pages"]),max(4,d["size"])))
    def ocr(self,full):
        self.require();indices=range(len(self.model.doc)) if full else [self.current];parts=[]
        d=resource("tessdata")
        if not d.is_dir():d=Path(__file__).parent/"tessdata"
        if not d.is_dir():raise ValueError("OCR 语言包缺失，请重新安装完整 Windows 版")
        QApplication.setOverrideCursor(Qt.WaitCursor)
        try:
            for i in indices:
                p=self.model.doc[i];tp=p.get_textpage_ocr(language="chi_sim+chi_tra+eng",dpi=200,full=True,tessdata=str(d))
                parts.append(f"第 {i+1} 页\n"+p.get_text(textpage=tp))
        finally:QApplication.restoreOverrideCursor()
        dlg=QDialog(self);dlg.setWindowTitle("OCR 识别结果");dlg.resize(640,480);layout=QVBoxLayout(dlg);edit=QTextEdit("\n\n".join(parts));layout.addWidget(edit)
        b=QPushButton("复制全文");b.clicked.connect(lambda:QApplication.clipboard().setText(edit.toPlainText()));layout.addWidget(b);dlg.exec()
    def delete_page(self):
        self.require()
        if QMessageBox.question(self,"删除页",f"删除第 {self.current+1} 页？")==QMessageBox.Yes:self.mutate(lambda:self.model.delete_page(self.current))
    def extract(self):
        self.require();text,ok=QInputDialog.getText(self,"提取页面","页码范围（如 1,3-5）",text=str(self.current+1))
        if ok:
            indices=page_range(text,len(self.model.doc));path,_=QFileDialog.getSaveFileName(self,"提取 PDF","","PDF (*.pdf)")
            if path:self.model.extract(indices,path)
    def merge(self):
        self.require();paths,_=QFileDialog.getOpenFileNames(self,"合并 PDF","","PDF (*.pdf)")
        if paths:self.mutate(lambda:self.model.append(paths))
    def split(self):
        self.require();n,ok=QInputDialog.getInt(self,"拆分 PDF","每份页数",1,1,len(self.model.doc))
        if ok:
            target=QFileDialog.getExistingDirectory(self,"选择输出目录")
            if target:self.model.split(n,target)
    def export_images(self):
        self.require();fmt,ok=QInputDialog.getItem(self,"导出图片","格式",["PNG","JPEG"],0,False)
        if not ok:return
        dpi,ok=QInputDialog.getInt(self,"导出图片","DPI",144,72,600,24)
        if not ok:return
        target=QFileDialog.getExistingDirectory(self,"选择图片输出目录")
        if target:self.model.export_images(target,dpi,"png" if fmt=="PNG" else "jpg")
    def export_text(self):
        self.require();path,_=QFileDialog.getSaveFileName(self,"导出纯文本","","Text (*.txt)")
        if path:Path(path).write_text(self.model.export_text(),encoding="utf-8")
    def export_annotations(self):
        self.require();path,_=QFileDialog.getSaveFileName(self,"导出标注摘要","","Markdown (*.md);;Text (*.txt)")
        if path:
            title=self.model.path.stem if self.model.path else "PDF 文档"
            text=f"# {title} — 标注摘要\n\n"+"\n".join(f"- 第 {i+1} 页 · {t} · {info.get('content','')}" for i,x,t,info,r in self.model.annotations())
            Path(path).write_text(text,encoding="utf-8")
    def info(self):
        self.require();m=self.model.doc.metadata
        p=self.model.doc[self.current];info=f"文档属性 · {len(self.model.doc)} 页 · {p.rect.width:.0f}×{p.rect.height:.0f} pt"
        data=dialog_form(self,info,[(k,label,m.get(k) or "") for k,label in [("title","标题"),("author","作者"),("subject","主题"),("keywords","关键字")]])
        if data:self.mutate(lambda:self.model.set_metadata(data))
    def add_bookmark(self):
        self.require();title,ok=QInputDialog.getText(self,"添加书签","名称",text=f"第 {self.current+1} 页")
        if ok and title:self.mutate(lambda:self.model.add_bookmark(title,self.current))
    def delete_bookmark(self):
        item=self.bookmarks.currentItem()
        if item:self.mutate(lambda:self.model.delete_bookmark(item.data(0,Qt.UserRole)[0]))
    def dragEnterEvent(self,e):
        if e.mimeData().hasUrls():e.acceptProposedAction()
    def dropEvent(self,e):
        for url in e.mimeData().urls():
            if url.isLocalFile() and url.toLocalFile().lower().endswith(".pdf"):self.run(lambda:self.open_path(url.toLocalFile()));break
    def closeEvent(self,e):
        if self.confirm_discard():e.accept()
        else:e.ignore()

def self_test(report):
    import tempfile,traceback
    app=QApplication(["PDFStudio-self-test"])
    with tempfile.TemporaryDirectory() as tmp:
        try:
            QSettings.setDefaultFormat(QSettings.IniFormat)
            QSettings.setPath(QSettings.IniFormat,QSettings.UserScope,tmp)
            path=Path(tmp)/"smoke.pdf"
            with pdf.open() as d:
                p=d.new_page();p.insert_text((72,72),"PDF Studio smoke test")
                p=d.new_page();p.insert_text((72,72),"second")
                d.save(path)
            w=MainWindow();w.show();w.open_path(str(path));app.processEvents()
            assert len(w.model.doc)==2 and len(w.pages)==2
            assert w.sidebar.count()==3 and w.tabs.count()==5
            for idx in range(5):w.tabs.setCurrentIndex(idx);app.processEvents()
            w.search.setText("smoke");app.processEvents();assert len(w.matches)==1
            w.mutate(lambda:w.model.duplicate(0));assert len(w.model.doc)==3
            w.history(False);assert len(w.model.doc)==2
            w.model.dirty=False;w.close();app.processEvents()
            Path(report).write_text("PASS: Qt window, tabs, sidebar, PDF render, search, duplicate and undo",encoding="utf-8")
            return 0
        except Exception:
            Path(report).write_text(traceback.format_exc(),encoding="utf-8")
            return 1

def main():
    if "--self-test" in sys.argv:
        os.environ.setdefault("QT_QPA_PLATFORM","offscreen")
        i=sys.argv.index("--self-test")
        sys.exit(self_test(sys.argv[i+1]))
    app=QApplication(sys.argv);app.setApplicationName("PDF Studio");app.setOrganizationName("PDF Studio")
    w=MainWindow();w.show()
    for value in sys.argv[1:]:
        if value.lower().endswith(".pdf") and Path(value).is_file():QTimer.singleShot(0,lambda:w.run(lambda:w.open_path(value)));break
    sys.exit(app.exec())
if __name__=="__main__":main()
