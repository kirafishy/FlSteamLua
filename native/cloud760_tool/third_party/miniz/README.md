# miniz

The ZIP reader is vendored from CloudRedirect's miniz 3.1.0 sources
(`f034260176b54252adef7e60c03a9e9cb5822467`, `src/common/miniz*`). Original
copyright and license notices are retained in the source files.

Only in-memory ZIP reading and decompression are built. The helper uses it to
decode Steam Cloud's single-entry `z` transport wrapper when the download
response reports different wire and raw sizes. Game files that are themselves
ZIP archives are preserved unchanged.
