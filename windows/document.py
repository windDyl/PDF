"""PDF Studio Windows: platform-neutral PDF operations backed by PyMuPDF."""
from pathlib import Path
import re
import os
import tempfile
import math
import pymupdf as pdf

WATERMARK = "PDF Studio Watermark"
def page_bounds(page):
    # PyMuPDF annotation coordinates are unrotated.
    return page.rect * page.derotation_matrix
def stamp_image(text,size,angle,color):
    # Render lettering into a transparent image before adding the removable stamp.
    font="china-s" if any(ord(ch)>127 for ch in text) else "helv"
    width=max(20,pdf.get_text_length(text,fontname=font,fontsize=size)+10)
    height=size*1.8+10
    with pdf.open() as d:
        a=math.radians(angle)
        w=abs(math.cos(a))*width+abs(math.sin(a))*height+12
        h=abs(math.sin(a))*width+abs(math.cos(a))*height+12
        p=d.new_page(width=w,height=h)
        center=pdf.Point(w/2,h/2)
        start=pdf.Point(center.x-width/2+5,center.y+size*.35)
        p.insert_text(start,text,fontname=font,fontsize=size,color=color,morph=(center,pdf.Matrix(angle)))
        return p.get_pixmap(matrix=pdf.Matrix(2,2),alpha=True).tobytes("png")
def page_range(text, count):
    if not text.strip(): return list(range(max(0,count)))
    result = []
    for part in re.split(r"[,，、;；\s]+", text.strip()):
        if not part:
            continue
        try:
            ends = re.split(r"[-–—~～]", part)
            a = int(ends[0]); b = int(ends[-1])
            if len(ends) > 2:
                continue
            # Preserve user order, exclude invalid pages and avoid duplicate indices.
            for n in range(max(1, min(a,b)), min(count, max(a,b)) + 1):
                if n-1 not in result:
                    result.append(n-1)
        except ValueError:
            continue
    return sorted(result)

class Document:
    def __init__(self):
        self.doc = None; self.path = None; self.undo = []; self.redo = []
        self.dirty = False
        self.password = None
    def open(self, filename, password=None):
        d = pdf.open(filename)
        if d.needs_pass and not (password and d.authenticate(password)):
            d.close(); raise PermissionError("PDF 需要正确的打开密码")
        if not d.is_pdf or len(d) == 0:
            d.close(); raise ValueError("无有效 PDF 页面")
        if self.doc is not None:
            self.doc.close()
        self.doc=d; self.path=Path(filename); self.undo.clear(); self.redo.clear()
        self.password=password; self.dirty=False
    def snapshot(self):
        # The working document may be changed by editing. Preserve encryption at write time.
        return self.doc.tobytes(garbage=3, deflate=True, encryption=pdf.PDF_ENCRYPT_NONE)
    def modify(self, label, op):
        before=self.snapshot()
        try:
            result=op(self.doc)
        except Exception:
            self.doc.close(); self.doc=pdf.open(stream=before,filetype="pdf")
            raise
        self.undo.append((label,before)); self.undo=self.undo[-40:]
        self.redo.clear(); self.dirty=True
        return result
    def restore(self, redo=False):
        source, target = (self.redo,self.undo) if redo else (self.undo,self.redo)
        if not source: return False
        label,data=source.pop(); target.append((label,self.snapshot()))
        self.doc.close(); self.doc=pdf.open(stream=data,filetype="pdf")
        self.dirty=True; return True
    def save(self, filename=None, user_password=None, owner_password=None):
        path=Path(filename or self.path)
        kwargs = dict(garbage=4,deflate=True)
        if owner_password is not None or user_password is not None:
            kwargs.update(encryption=pdf.PDF_ENCRYPT_AES_256,owner_pw=owner_password or user_password,
                          user_pw=user_password or "",permissions=pdf.PDF_PERM_ACCESSIBILITY | pdf.PDF_PERM_PRINT)
        elif self.password:
            # Never silently write an opened encrypted PDF as an unprotected document.
            raise PermissionError("该文档已加密，请使用“加密保护并另存”明确设置密码。")
        fd,tmp=tempfile.mkstemp(suffix=".pdf",dir=path.parent); os.close(fd)
        try:
            self.doc.save(tmp,**kwargs)
            with pdf.open(tmp) as check:
                if check.needs_pass:
                    if not check.authenticate(user_password or owner_password or ""):
                        raise ValueError("加密文件验收失败")
                if len(check)!=len(self.doc): raise ValueError("保存页数校验失败")
            os.replace(tmp,path)
        finally:
            if os.path.exists(tmp): os.unlink(tmp)
        self.path=path; self.password=user_password or owner_password; self.dirty=False
    def insert_blank(self,index):
        def op(d):
            rect=d[index].rect
            d.new_page(pno=index+1,width=rect.width,height=rect.height)
        self.modify("插入空白页",op)
    def duplicate(self,index):
        self.modify("复制页",lambda d:d.fullcopy_page(index,to=index+1))
    def delete_page(self,index):
        if len(self.doc)<=1: raise ValueError("不能删除最后一页")
        self.modify("删除页",lambda d:d.delete_page(index))
    def move_page(self,source,target):
        if source==target:return
        def op(d):
            order=list(range(len(d))); order.insert(target,order.pop(source)); d.select(order)
        self.modify("重排页面",op)
    def rotate(self,index,degrees):
        self.modify("旋转页",lambda d:d[index].set_rotation((d[index].rotation+degrees)%360))
    def extract(self,indices,path):
        if not indices: raise ValueError("没有有效页面")
        with pdf.open() as dest:
            for i in indices: dest.insert_pdf(self.doc,from_page=i,to_page=i)
            dest.set_metadata({k:v for k,v in self.doc.metadata.items() if v and k in {"title","author","subject","keywords","creator","producer","creationDate","modDate","trapped"}})
            dest.save(path,garbage=4,deflate=True)
    def append(self,paths):
        def op(d):
            for path in paths:
                with pdf.open(path) as src:
                    if src.needs_pass: raise PermissionError("请先解锁待合并的 PDF")
                    d.insert_pdf(src)
        self.modify("合并 PDF",op)
    def split(self,n,directory):
        if n<=0: raise ValueError("每份页数必须大于零")
        for start in range(0,len(self.doc),n):
            self.extract(list(range(start,min(start+n,len(self.doc)))),Path(directory)/f"part-{start//n+1:03}.pdf")
    def export_images(self, directory, dpi=144, extension="png"):
        for i,p in enumerate(self.doc):
            p.get_pixmap(dpi=dpi,alpha=False).save(str(Path(directory)/f"page-{i+1:04}.{extension}"))
    def export_text(self):
        return "\n\n".join(p.get_text() for p in self.doc)
    def annotations(self):
        for i,p in enumerate(self.doc):
            for a in p.annots() or []:
                yield i,a.xref,a.type[1],dict(a.info),pdf.Rect(a.rect)
    def add_bookmark(self,title,index):
        self.modify("新增书签",lambda d:d.set_toc(d.get_toc()+[[1,title,index+1]]))
    def delete_bookmark(self,index):
        def op(d):
            toc=d.get_toc(); level=toc[index][0]; end=index+1
            while end<len(toc) and toc[end][0]>level: end+=1
            del toc[index:end]; d.set_toc(toc)
        self.modify("删除书签",op)
    def set_metadata(self,values):
        def op(d):
            m={k:v for k,v in d.metadata.items() if k in {"title","author","subject","keywords","creator","producer","creationDate","modDate","trapped"}}
            m.update(values); d.set_metadata(m)
        self.modify("编辑属性",op)
    def annotate(self,index,tool,rect,points=None,color=(1,0.8,0),width=2,text="",size=14):
        def op(d):
            p=d[index]; r=pdf.Rect(rect) & page_bounds(p)
            if r.is_empty and tool not in ('note','stamp'): raise ValueError("请选中有效区域")
            if tool in ('highlight','underline','strikeOut'):
                words=p.get_text("words"); boxes=[pdf.Rect(w[:4]) for w in words if pdf.Rect(w[:4]).intersects(r)]
                if not boxes: raise ValueError("请选择文字")
                a=getattr(p,{"highlight":"add_highlight_annot","underline":"add_underline_annot","strikeOut":"add_strikeout_annot"}[tool])(boxes)
                a.set_colors(stroke=color); a.update()
            elif tool=="ink":
                if not points or len(points)<2: raise ValueError("请绘制线条")
                a=p.add_ink_annot([[(float(x[0]),float(x[1])) for x in points]]); a.set_colors(stroke=color); a.set_border(width=width); a.update()
            elif tool in ("line","arrow"):
                a=p.add_line_annot(points[0],points[-1]); a.set_colors(stroke=color); a.set_border(width=width)
                if tool=="arrow": a.set_line_ends(pdf.PDF_ANNOT_LE_NONE,pdf.PDF_ANNOT_LE_OPEN_ARROW)
                a.update()
            elif tool in ("square","circle"):
                a=(p.add_rect_annot if tool=="square" else p.add_circle_annot)(r)
                a.set_colors(stroke=color); a.set_border(width=width); a.update()
            elif tool=="note":
                a=p.add_text_annot(r.tl,text or "备注"); a.set_colors(stroke=color); a.update()
            elif tool in ("freeText","stamp"):
                a=p.add_freetext_annot(r,text,fontsize=size,fontname="helv",text_color=color)
                if tool=="stamp": a.set_info(subject="PDF Studio Stamp")
                a.update()
            elif tool=="redact":
                p.add_redact_annot(r,fill=(0,0,0),cross_out=False)
            else: raise ValueError("未知标注工具")
        self.modify(tool,op)
    def delete_annotation(self,index,xref):
        def op(d):
            p=d[index]; a=p.load_annot(xref); p.delete_annot(a)
        self.modify("删除标注",op)
    def move_annotation(self,index,xref,dx,dy):
        def op(d):
            p=d[index]; a=p.load_annot(xref); r=a.rect
            nr=pdf.Rect(r.x0+dx,r.y0+dy,r.x1+dx,r.y1+dy)
            if not page_bounds(p).contains(nr): raise ValueError("标注不能超出页面")
            kind=a.type[1]
            if kind in ("Ink","Line","Highlight","Underline","StrikeOut"):
                shift=lambda pt:pdf.Point(pt[0]+dx,pt[1]+dy)
                vertices=a.vertices
                info={k:v for k,v in a.info.items() if k in ("content","title","subject","creationDate","modDate") and v}
                if kind=="Ink":new=p.add_ink_annot([[tuple(shift(x)) for x in line] for line in vertices])
                elif kind=="Line":
                    new=p.add_line_annot(shift(vertices[0]),shift(vertices[1]))
                    new.set_line_ends(*a.line_ends)
                else:
                    quads=[pdf.Quad([shift(x) for x in vertices[i:i+4]]) for i in range(0,len(vertices),4)]
                    new=getattr(p,{"Highlight":"add_highlight_annot","Underline":"add_underline_annot","StrikeOut":"add_strikeout_annot"}[kind])(quads)
                if a.colors.get("stroke"):new.set_colors(stroke=a.colors["stroke"])
                if kind in ("Ink","Line"):new.set_border(width=a.border.get("width") or 1)
                if a.opacity>=0:new.set_opacity(a.opacity)
                new.set_info(info);new.update();p.delete_annot(a)
            else:
                if a.set_rect(nr) is False:raise ValueError("当前标注类型不支持移动")
        self.modify("移动标注",op)
    def edit_annotation(self,index,xref,text,size=0,color=None):
        def op(d):
            p=d[index];a=p.load_annot(xref)
            if a.type[1] not in ("Text","FreeText"):raise ValueError("该标注不可编辑文本")
            a.set_info(content=text)
            if a.type[1]=="Text":
                if color:a.set_colors(stroke=color)
                a.update()
            else:
                options={}
                if size>0:options["fontsize"]=size
                if color:options["text_color"]=color
                a.update(**options)
        self.modify("编辑标注",op)
    def clear_annotations(self,index):
        def op(d):
            p=d[index]
            for x in [a.xref for a in p.annots() or []]:
                p.delete_annot(p.load_annot(x))
        self.modify("清页",op)
    def apply_redactions(self):
        def op(d):
            count=0
            for p in d:
                if any(a.type[1]=="Redact" for a in p.annots() or []):
                    p.apply_redactions(); count+=1
            return count
        return self.modify("应用密文",op)
    def replace_text(self,index,rect,text,color=None,size=None,background=None):
        # Exact geometric selection, not a text-wide replacement; use line/span style
        # and avoid redacting neighbouring glyphs on repeated words.
        def op(d):
            p=d[index]; r=pdf.Rect(rect)&page_bounds(p)
            if any(a.type[1]=="Redact" for a in p.annots() or []):raise ValueError("当前页有待应用的密文标注，请先处理，避免误应用其他密文")
            if r.is_empty: raise ValueError("没有选中内容")
            spans=[s for b in p.get_text("dict")["blocks"] if "lines" in b for l in b["lines"] for s in l["spans"] if pdf.Rect(s["bbox"]).intersects(r)]
            if not spans: raise ValueError("选区没有可编辑文本")
            span=spans[0]; fs=size or span["size"]
            c=color or tuple(((span["color"]>>n)&255)/255 for n in (16,8,0))
            # Sample adjacent rendered background. If the area is not uniform,
            # no claim of pixel-level fidelity is made.
            if background is None:
                try:
                    sample=pdf.Rect(max(p.rect.x0,r.x0-2),max(p.rect.y0,r.y0-2),r.x0,r.y1)&p.rect
                    pix=p.get_pixmap(clip=sample,alpha=False)
                    rgb=pix.pixel(0,max(0,pix.height//2))
                    bg=tuple(x/255 for x in rgb[:3])
                except Exception: bg=(1,1,1)
            else: bg=background
            p.add_redact_annot(r,fill=bg,cross_out=False)
            p.apply_redactions(images=0,graphics=0,text=0)
            # A textbox that doesn't fit is an error and gets rolled back.
            font="china-s" if any(ord(ch)>127 for ch in text) else ("cour" if "courier" in span["font"].lower() else "tiro" if "times" in span["font"].lower() else "helv")
            if "\n" not in text and r.y0<=span["origin"][1]<=r.y1:
                tw=pdf.get_text_length(text,fontname=font,fontsize=fs)
                if tw>r.width and tw>0:
                    if size: raise ValueError("指定字号无法容纳新文本，请减小字号")
                    fs*=r.width/tw
                p.insert_text((r.x0,span["origin"][1]),text,fontsize=fs,fontname=font,color=c)
            else:
                placed=p.insert_textbox(r,text,fontsize=fs,fontname=font,color=c)
                if placed<0: raise ValueError("文本超出选区，请调小字体或扩大选区")
        self.modify("编辑文本",op)
    def image_annotation(self,index,rect,source,label="图片"):
        def op(d):
            a=d[index].add_stamp_annot(pdf.Rect(rect),source)
            a.set_info(subject="PDF Studio "+label,content=label)
        self.modify(label,op)
    def insert_image(self,index,rect,path):
        self.image_annotation(index,rect,str(path))
    def watermark(self,text,size=48,opacity=.22,angle=-35,indices=None,color=(.5,.5,.5)):
        def op(d):
            for n in (range(len(d)) if indices is None else indices):
                p=d[n]; r=page_bounds(p)
                png=stamp_image(text,size,angle,color)
                im=pdf.Pixmap(png)
                w=im.width/2;h=im.height/2;scale=min(1,r.width*.9/w,r.height*.9/h)
                w*=scale;h*=scale;center=(r.tl+r.br)/2
                box=pdf.Rect(center.x-w/2,center.y-h/2,center.x+w/2,center.y+h/2)
                a=p.add_stamp_annot(box,png)
                a.set_info(subject=WATERMARK,content=text); a.set_opacity(opacity)
        self.modify("添加水印",op)
    def remove_watermark(self,indices=None):
        def op(d):
            for n in (range(len(d)) if indices is None else indices):
                p=d[n]
                for x in [a.xref for a in p.annots() or [] if a.info.get("subject")==WATERMARK or a.type[1]=="Watermark"]:
                    p.delete_annot(p.load_annot(x))
        self.modify("移除水印",op)
    def header_footer(self,header,footer,page_numbers,indices=None,size=10):
        def op(d):
            for n in (range(len(d)) if indices is None else indices):
                p=d[n]; r=page_bounds(p)
                if header:p.insert_textbox(pdf.Rect(24,10,r.width-24,36),header,fontsize=size,fontname="china-s",align=1)
                f=footer+(f"   第 {n+1} / {len(d)} 页" if page_numbers else "")
                if f.strip():p.insert_textbox(pdf.Rect(24,r.height-30,r.width-24,r.height-8),f,fontsize=size,fontname="china-s",align=1)
        self.modify("页眉页脚",op)
