# Sample documents

Small original documents for the conversion tests, with no third-party material. The `seed.fodt`, `seed.fods` and `seed.fodp` files are written by hand. The official LibreOffice 26.8.4 Linux build made the rest from them.

That same build then ran the six target conversions, all with exit code 0. A correct conversion must match what it produced:

- **`seed.docx` to PDF:** 1 page, containing `Marker WRITER-4711`, `Accents: é ü ñ` and a table with `Widgets` and `42`.
- **`seed.xlsx` to PDF:** 1 page, containing `CALC-4712` and a `Total` of `42`.
- **`seed.pptx` to PDF:** 2 pages, containing `IMPRESS-4713` on the first and `Slide two: summary` on the second.
- **`seed.doc` to docx, `seed.xls` to xlsx, `seed.ppt` to pptx:** the results reopen with the same text.

The reference PDFs embed Liberation Sans and Liberation Serif.
