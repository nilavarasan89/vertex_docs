import fs from "fs";
import path from "path";
import { PDFDocument, rgb, StandardFonts } from "pdf-lib";
import { Document, Paragraph, TextRun, HeadingLevel, Packer } from "docx";
import * as xlsx from "xlsx";
import { createWorker } from "tesseract.js";
import { PDFParse } from "pdf-parse";
import { AppError } from "../errors/app-error";
import { DocumentService } from "./document.service";
import { prisma } from "../lib/prisma";

export interface OcrJobStatus {
  id: string;
  userId: string;
  status: "queued" | "processing" | "completed" | "failed" | "cancelled";
  stage: string;
  progress: number; // 0.0 to 1.0
  currentPage: number;
  totalPages: number;
  result?: any;
  error?: string;
  createdAt: Date;
  updatedAt: Date;
}

export class OcrService {
  private static jobs = new Map<string, OcrJobStatus>();

  /**
   * Analyzes PDF pages to identify scanned pages, digital pages, page rotations, and quality.
   */
  public static async analyzePdf(buffer: Buffer): Promise<{
    totalPages: number;
    scannedPages: number[];
    digitalPages: number[];
    rotatedPages: Record<number, number>;
    detectedLanguages: Array<{ code: string; name: string }>;
    isMixedLanguage: boolean;
    recommendations: string[];
  }> {
    if (!buffer || buffer.length === 0) {
      throw new AppError(400, "BadRequest", "PDF buffer is empty or missing.");
    }

    const parser = new PDFParse({ data: buffer });
    const parsed = await parser.getText();
    const totalPages = parsed.pages?.length || 1;
    const rawText = parsed.text || "";

    const splitPages = parsed.pages?.map((p: any) => (p.text || "").trim()) || rawText.split(/\f|\n{4,}/).map((t: string) => t.trim());
    const scannedPages: number[] = [];
    const digitalPages: number[] = [];

    for (let i = 0; i < totalPages; i++) {
      const pageNum = i + 1;
      const text = splitPages[i] || "";
      if (text.length < 25) {
        scannedPages.push(pageNum);
      } else {
        digitalPages.push(pageNum);
      }
    }

    // Inspect page rotations via pdf-lib
    const pdfDoc = await PDFDocument.load(buffer, { ignoreEncryption: true });
    const rotatedPages: Record<number, number> = {};
    for (let i = 0; i < totalPages; i++) {
      const page = pdfDoc.getPage(i);
      const rotation = page.getRotation().angle;
      if (rotation !== 0) {
        rotatedPages[i + 1] = rotation;
      }
    }

    // Language detection from text
    const langResult = this.detectLanguageFromText(rawText);

    const recommendations: string[] = [];
    if (scannedPages.length > 0) {
      recommendations.push(
        `Document contains ${scannedPages.length} scanned page(s). Optical recognition will extract text.`
      );
    }
    if (Object.keys(rotatedPages).length > 0) {
      recommendations.push(
        `${Object.keys(rotatedPages).length} page(s) appear rotated. Automatic orientation correction is recommended.`
      );
    }
    if (scannedPages.length > 0 && digitalPages.length > 0) {
      recommendations.push(
        `Mixed document detected: digital text on ${digitalPages.length} page(s) will be preserved with native fidelity.`
      );
    }

    return {
      totalPages,
      scannedPages,
      digitalPages,
      rotatedPages,
      detectedLanguages: langResult.languages,
      isMixedLanguage: langResult.isMixed,
      recommendations,
    };
  }

  /**
   * Fast script & linguistic detection from Unicode code ranges and vocabulary.
   */
  public static detectLanguageFromText(text: string): {
    languages: Array<{ code: string; name: string }>;
    confidence: number;
    isMixed: boolean;
  } {
    if (!text || text.trim().length < 10) {
      return {
        languages: [{ code: "eng", name: "English" }],
        confidence: 0.5,
        isMixed: false,
      };
    }

    let tamil = 0;
    let devanagari = 0;
    let telugu = 0;
    let malayalam = 0;
    let latin = 0;
    let totalLetters = 0;

    for (let i = 0; i < text.length; i++) {
      const code = text.charCodeAt(i);
      if (code >= 0x0b80 && code <= 0x0bff) {
        tamil++;
        totalLetters++;
      } else if (code >= 0x0900 && code <= 0x097f) {
        devanagari++;
        totalLetters++;
      } else if (code >= 0x0c00 && code <= 0x0c7f) {
        telugu++;
        totalLetters++;
      } else if (code >= 0x0d00 && code <= 0x0d7f) {
        malayalam++;
        totalLetters++;
      } else if (
        (code >= 65 && code <= 90) ||
        (code >= 97 && code <= 122) ||
        (code >= 192 && code <= 591)
      ) {
        latin++;
        totalLetters++;
      }
    }

    if (totalLetters === 0) {
      return {
        languages: [{ code: "eng", name: "English" }],
        confidence: 0.5,
        isMixed: false,
      };
    }

    const langs: Array<{ code: string; name: string }> = [];
    if (tamil / totalLetters >= 0.05) langs.push({ code: "tam", name: "Tamil" });
    if (devanagari / totalLetters >= 0.05) langs.push({ code: "hin", name: "Hindi" });
    if (telugu / totalLetters >= 0.05) langs.push({ code: "tel", name: "Telugu" });
    if (malayalam / totalLetters >= 0.05) langs.push({ code: "mal", name: "Malayalam" });
    if (latin / totalLetters >= 0.05 || langs.length === 0) {
      langs.unshift({ code: "eng", name: "English" });
    }

    const isMixed = langs.length > 1;
    const confidence = isMixed ? 0.92 : 0.96;

    return {
      languages: langs,
      confidence,
      isMixed,
    };
  }

  /**
   * Performs full OCR processing using pdf-parse + tesseract.js for scanned pages
   * (supporting eng, tam, hin, tel, mal, kan, fra, spa, deu, etc.),
   * builds Searchable PDF, Word DOCX, and extracted Tables XLSX outputs.
   */
  public static async processOcr(
    buffer: Buffer,
    options: {
      userId: string;
      originalName?: string;
      mode?: "standard" | "advanced";
      languages?: string[];
      saveToVault?: boolean;
      pages?: number[];
    }
  ): Promise<{
    searchablePdfBuffer: Buffer;
    docxBuffer: Buffer;
    xlsxBuffer: Buffer;
    fullText: string;
    pages: Array<{ pageNumber: number; text: string; isScanned: boolean; confidence?: number }>;
    tables: Array<{ pageNumber: number; rows: string[][] }>;
    totalWords: number;
    scannedPagesCount: number;
    averageConfidence?: number;
    detectedLanguages: Array<{ code: string; name: string }>;
    warnings: string[];
    savedDocument?: any;
  }> {
    const analysis = await this.analyzePdf(buffer);
    const pdfDoc = await PDFDocument.load(buffer, { ignoreEncryption: true });
    const totalPages = pdfDoc.getPageCount();

    const parser = new PDFParse({ data: buffer });
    const parsed = await parser.getText();
    const splitPages =
      parsed.pages?.map((p: any) => (p.text || "").trim()) ||
      (parsed.text || "").split(/\f|\n{4,}/).map((t: string) => t.trim());

    const allowedPages =
      options.pages && options.pages.length > 0 ? new Set(options.pages) : null;
    const requestedLangs = (options.languages && options.languages.length > 0
      ? options.languages
      : ["eng"]
    ).map((l) => l.trim().toLowerCase());
    const tesseractLang = requestedLangs.join("+");

    const pagesResult: Array<{
      pageNumber: number;
      text: string;
      isScanned: boolean;
      confidence?: number;
    }> = [];
    const extractedTables: Array<{ pageNumber: number; rows: string[][] }> = [];
    const warnings: string[] = [];
    let fullText = "";
    let totalWords = 0;
    let scannedPagesCount = 0;
    let confidenceSum = 0;
    let confidenceCount = 0;

    const font = await pdfDoc.embedFont(StandardFonts.Helvetica);
    let worker: any = null;

    const ensureWorker = async () => {
      if (worker) return worker;
      worker = await createWorker(tesseractLang);
      return worker;
    };

    try {
      for (let i = 0; i < totalPages; i++) {
        const pageNum = i + 1;
        if (allowedPages && !allowedPages.has(pageNum)) {
          continue;
        }
        const isScanned = analysis.scannedPages.includes(pageNum);
        let pageText = splitPages[i] || "";
        let pageConfidence: number | undefined;

        if (isScanned) {
          scannedPagesCount++;
          try {
            const shot = await parser.getScreenshot({
              partial: [pageNum],
              scale: options.mode === "advanced" ? 2.5 : 2.0,
              imageBuffer: true,
            });
            const pageShot = shot?.pages?.[0]?.data;
            if (pageShot && pageShot.length > 0) {
              const ocrWorker = await ensureWorker();
              const res = await ocrWorker.recognize(Buffer.from(pageShot));
              const recognizedText = (res?.data?.text || "").trim();
              if (recognizedText.length > 0) {
                pageText = recognizedText;
              }
              if (typeof res?.data?.confidence === "number" && res.data.confidence > 0) {
                pageConfidence = parseFloat(res.data.confidence.toFixed(1));
                confidenceSum += pageConfidence;
                confidenceCount++;
              }
            }
          } catch (ocrErr: any) {
            warnings.push(
              `Page ${pageNum} OCR fallback warning: ${ocrErr?.message || "Tesseract recognition unavailable"}`
            );
          }

          if (pageText.length > 0) {
            const page = pdfDoc.getPage(i);
            const { height } = page.getSize();
            const safeText = pageText
              .replace(/[\u2018\u2019]/g, "'")
              .replace(/[\u201C\u201D]/g, '"')
              .replace(/[\u2013\u2014]/g, "-")
              .replace(/[^\x20-\x7E\xA0-\xFF]/g, " ")
              .substring(0, 1200);
            if (safeText.trim().length > 0) {
              page.drawText(safeText, {
                x: 20,
                y: height - 40,
                size: 8,
                font,
                color: rgb(0, 0, 0),
                opacity: 0.01,
              });
            }
          }
        } else if (pageText.length > 0) {
          pageConfidence = 100;
        }

        // Extract tabular rows on this page (multi-space, tab, or pipe separated)
        const tableRows: string[][] = [];
        for (const line of pageText.split("\n")) {
          const trimmed = line.trim();
          if (!trimmed) continue;
          if (trimmed.includes("|") || trimmed.includes("\t") || /\s{3,}/.test(trimmed)) {
            const cols = trimmed
              .split(/\||\t|\s{3,}/)
              .map((c: string) => c.trim())
              .filter(Boolean);
            if (cols.length >= 2) {
              tableRows.push(cols);
            }
          }
        }
        if (tableRows.length >= 2) {
          extractedTables.push({ pageNumber: pageNum, rows: tableRows });
        }

        const words = pageText.split(/\s+/).filter(Boolean).length;
        totalWords += words;
        fullText += `--- Page ${pageNum} ---\n${pageText}\n\n`;

        pagesResult.push({
          pageNumber: pageNum,
          text: pageText,
          isScanned,
          confidence: pageConfidence,
        });
      }
    } finally {
      if (worker) {
        try {
          await worker.terminate();
        } catch (_) {}
      }
      try {
        await parser.destroy();
      } catch (_) {}
    }

    const searchablePdfBuffer = Buffer.from(await pdfDoc.save());

    // Generate Word DOCX output
    const docxParagraphs = fullText.split("\n").filter((p) => p.trim().length > 0);
    const docxFile = new Document({
      sections: [
        {
          children: [
            new Paragraph({
              text: `${options.originalName || "Document"} (OCR Searchable)`,
              heading: HeadingLevel.TITLE,
            }),
            ...docxParagraphs.map(
              (p) =>
                new Paragraph({
                  children: [new TextRun(p)],
                })
            ),
          ],
        },
      ],
    });
    const docxBuffer = await Packer.toBuffer(docxFile);

    // Generate XLSX workbook from extracted tables (or fallback text rows)
    const wb = xlsx.utils.book_new();
    if (extractedTables.length > 0) {
      for (const tbl of extractedTables) {
        const ws = xlsx.utils.aoa_to_sheet(tbl.rows);
        xlsx.utils.book_append_sheet(wb, ws, `Page_${tbl.pageNumber}`);
      }
    } else {
      const textRows = fullText
        .split("\n")
        .map((l) => l.trim())
        .filter(Boolean)
        .map((l) => [l]);
      const ws = xlsx.utils.aoa_to_sheet(textRows.length > 0 ? textRows : [["No tabular data detected"]]);
      xlsx.utils.book_append_sheet(wb, ws, "OCR_Text");
    }
    const xlsxBuffer = Buffer.from(xlsx.write(wb, { type: "buffer", bookType: "xlsx" }));

    const detected = this.detectLanguageFromText(fullText);
    const averageConfidence =
      confidenceCount > 0 ? parseFloat((confidenceSum / confidenceCount).toFixed(1)) : undefined;

    let savedDocument = null;
    if (options.saveToVault !== false && options.userId) {
      const baseName = (options.originalName || "document").replace(/\.pdf$/i, "");
      savedDocument = await DocumentService.saveBufferAsDocument(
        options.userId,
        searchablePdfBuffer,
        {
          title: `${baseName} (Searchable OCR)`,
          originalName: `${baseName}_searchable.pdf`,
          description: `Searchable PDF generated via Vertex OCR (${totalWords} words)`,
        }
      );
    }

    return {
      searchablePdfBuffer,
      docxBuffer: Buffer.from(docxBuffer),
      xlsxBuffer,
      fullText,
      pages: pagesResult,
      tables: extractedTables,
      totalWords,
      scannedPagesCount,
      averageConfidence,
      detectedLanguages: detected.languages,
      warnings,
      savedDocument,
    };
  }

  // --- Background Job Management ---
  public static createJob(userId: string, totalPages: number = 1): OcrJobStatus {
    const id = `ocr_job_${Date.now()}_${Math.random().toString(36).substring(2, 8)}`;
    const job: OcrJobStatus = {
      id,
      userId,
      status: "queued",
      stage: "Queued for OCR processing",
      progress: 0.0,
      currentPage: 0,
      totalPages,
      createdAt: new Date(),
      updatedAt: new Date(),
    };
    this.jobs.set(id, job);
    return job;
  }

  public static getJob(jobId: string, userId: string): OcrJobStatus | undefined {
    const job = this.jobs.get(jobId);
    if (!job || job.userId !== userId) return undefined;
    return job;
  }

  public static updateJob(jobId: string, updates: Partial<OcrJobStatus>): void {
    const job = this.jobs.get(jobId);
    if (job) {
      Object.assign(job, updates, { updatedAt: new Date() });
    }
  }

  public static cancelJob(jobId: string, userId: string): boolean {
    const job = this.jobs.get(jobId);
    if (!job || job.userId !== userId) return false;
    job.status = "cancelled";
    job.stage = "Cancelled by user";
    job.updatedAt = new Date();
    return true;
  }
}
