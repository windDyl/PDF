import tempfile
import unittest
from pathlib import Path
import pymupdf as pdf
from document import Document,page_range,WATERMARK

class DocumentTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory()
        self.dir=Path(self.tmp.name);self.path=self.dir/"example.pdf"
        with pdf.open() as d:
            p=d.new_page(width=595,height=842);p.insert_text((72,72),"hello PDF hello PDF",fontsize=14)
            p=d.new_page(width=842,height=595);p.insert_text((72,72),"second page",fontsize=14)
            d.set_metadata({"title":"Example","author":"Test"})
            d.set_toc([[1,"First",1],[1,"Second",2]]);d.save(self.path)
        self.m=Document();self.m.open(self.path)
    def tearDown(self):
        if self.m.doc:self.m.doc.close()
        self.tmp.cleanup()
    def test_ranges(self):
        self.assertEqual(page_range("",3),[0,1,2])
        self.assertEqual(page_range("3-1，2;9",3),[0,1,2])
    def test_pages_history(self):
        self.m.insert_blank(0);self.assertEqual(len(self.m.doc),3)
        self.m.duplicate(0);self.assertEqual(len(self.m.doc),4)
        self.m.rotate(0,90);self.assertEqual(self.m.doc[0].rotation,90)
        self.m.delete_page(0);self.assertEqual(len(self.m.doc),3)
        self.assertTrue(self.m.restore());self.assertEqual(len(self.m.doc),4)
        self.assertTrue(self.m.restore(True));self.assertEqual(len(self.m.doc),3)
    def test_annotate_and_redact(self):
        r=self.m.doc[0].search_for("hello")[0]
        self.m.annotate(0,"highlight",r)
        self.m.annotate(0,"note",pdf.Rect(90,120,105,140),text="测试")
        self.m.annotate(0,"freeText",pdf.Rect(80,160,200,205),text="测试 ABC")
        self.m.annotate(0,"ink",pdf.Rect(80,240,130,280),[pdf.Point(80,240),pdf.Point(130,280)])
        self.m.annotate(0,"redact",r)
        self.m.apply_redactions()
        self.assertEqual(len(self.m.doc[0].search_for("hello")),1)
        self.assertEqual(len(list(self.m.annotations())),4)
        self.assertTrue(self.m.restore())
    def test_watermark_bookmark_metadata_and_exports(self):
        self.m.watermark("DRAFT",18,indices=[0])
        self.assertEqual(sum(a[3].get("subject")==WATERMARK for a in self.m.annotations()),1)
        self.m.save(self.dir/"watermarked.pdf")
        self.m.open(self.dir/"watermarked.pdf")
        self.m.remove_watermark()
        self.assertEqual(sum(a[3].get("subject")==WATERMARK for a in self.m.annotations()),0)
        self.m.add_bookmark("More",1);self.assertEqual(len(self.m.doc.get_toc()),3)
        self.m.delete_bookmark(2);self.assertEqual(len(self.m.doc.get_toc()),2)
        self.m.set_metadata({"title":"Edited"})
        self.assertEqual(self.m.doc.metadata["title"],"Edited")
        self.m.header_footer("header","footer",True,[1])
        self.assertIn("footer",self.m.doc[1].get_text())
        self.m.extract([1],self.dir/"slice.pdf")
        with pdf.open(self.dir/"slice.pdf") as d:self.assertEqual(len(d),1)
        self.m.export_images(self.dir,72);self.assertTrue((self.dir/"page-0001.png").exists())
        self.assertIn("second page",self.m.export_text())
    def test_encryption(self):
        target=self.dir/"encrypted.pdf"
        self.m.save(target,"sample","owner")
        with pdf.open(target) as d:
            self.assertTrue(d.needs_pass);self.assertFalse(d.authenticate("wrong"));self.assertTrue(d.authenticate("sample"))
        with self.assertRaises(PermissionError):self.m.save(self.dir/"unsafe.pdf")
    def test_repeated_text_and_ink_movement(self):
        p=self.m.doc[0];rect=p.search_for("hello")[1]
        self.m.replace_text(0,rect,"world")
        self.assertEqual(len(self.m.doc[0].search_for("hello")),1)
        self.assertEqual(len(self.m.doc[0].search_for("world")),1)
        self.m.annotate(0,"ink",pdf.Rect(80,240,130,280),[pdf.Point(80,240),pdf.Point(130,280)])
        old=list(self.m.annotations())[0]
        self.m.move_annotation(old[0],old[1],20,10)
        new=list(self.m.annotations())[0]
        self.assertAlmostEqual(new[4].x0-old[4].x0,20,delta=1)
    def test_image_stamp_and_edit(self):
        self.m.annotate(0,"note",pdf.Rect(90,120,110,140),text="old")
        note=list(self.m.annotations())[0]
        self.m.edit_annotation(note[0],note[1],"new")
        self.assertEqual(list(self.m.annotations())[0][3]["content"],"new")
        pix=self.m.doc[0].get_pixmap(clip=pdf.Rect(0,0,40,40),alpha=True)
        self.m.image_annotation(0,pdf.Rect(120,300,220,400),pix.tobytes("png"),"签名")
        annot=[a for a in self.m.annotations() if a[3].get("subject")=="PDF Studio 签名"][0]
        self.m.move_annotation(annot[0],annot[1],10,12)
        moved=[a for a in self.m.annotations() if a[3].get("subject")=="PDF Studio 签名"][0]
        self.assertAlmostEqual(moved[4].x0-annot[4].x0,10,delta=1)
        self.m.delete_annotation(moved[0],moved[1])
        self.assertFalse(any(a[3].get("subject")=="PDF Studio 签名" for a in self.m.annotations()))
    @unittest.skipUnless((Path(__file__).parent/"tessdata"/"eng.traineddata").exists(),"OCR language files not installed")
    def test_ocr(self):
        with pdf.open() as d:
            page=d.new_page(width=400,height=180);page.insert_text((30,90),"WINDOWS TEST",fontsize=28)
            png=page.get_pixmap(dpi=180).tobytes("png")
        with pdf.open() as d:
            page=d.new_page(width=400,height=180);page.insert_image(page.rect,stream=png)
            tp=page.get_textpage_ocr(language="eng",dpi=200,full=True,tessdata=str(Path(__file__).parent/"tessdata"))
            self.assertIn("WINDOWS",page.get_text(textpage=tp).upper())
    def test_failed_edit_rolls_back(self):
        before=self.m.snapshot()
        with self.assertRaises(RuntimeError):
            def bad(d):d.delete_page(0);raise RuntimeError("intentional")
            self.m.modify("bad",bad)
        self.assertEqual(len(self.m.doc),2);self.assertIn("hello PDF",self.m.doc[0].get_text())

if __name__=="__main__":unittest.main()
