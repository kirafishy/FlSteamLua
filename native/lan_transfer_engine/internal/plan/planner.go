package plan

import (
	"context"
	"crypto/sha1"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"

	"flsteamlua/lan_transfer_engine/internal/model"
	"flsteamlua/lan_transfer_engine/internal/protocol"
)

const fixedChunkSize = 4 * 1024 * 1024

var manifestReferencePattern = regexp.MustCompile(`(?i)setManifestid\s*\(\s*(\d+)\s*,\s*["'](\d+)["']`)

type Builder struct {
	Config               model.Config
	Keys                 map[uint32][]byte
	AllowMissingOfficial bool
	Context              context.Context
}

func (b *Builder) Build(game model.GameInput) (*model.Plan, error) {
	if game.AppID == 0 || strings.TrimSpace(game.InstallPath) == "" {
		return nil, fmt.Errorf("installed game and AppID are required")
	}
	acfPath := filepath.Join(game.LibraryPath, "steamapps", fmt.Sprintf("appmanifest_%d.acf", game.AppID))
	acfBytes, err := os.ReadFile(acfPath)
	if err != nil && !os.IsNotExist(err) {
		return nil, err
	}
	luaContent := ""
	if game.LuaPath != "" {
		if bytes, err := os.ReadFile(game.LuaPath); err == nil {
			luaContent = string(bytes)
		}
	}
	refs, err := manifestReferences(string(acfBytes), luaContent)
	if err != nil {
		return nil, err
	}
	loaded, missing, encrypted, err := b.loadManifests(game.LibraryPath, refs)
	if err != nil {
		return nil, err
	}
	officialByPath := make(map[string]ManifestFile)
	for _, manifest := range loaded {
		if manifest.FilenamesEncrypted {
			continue
		}
		for _, file := range manifest.Files {
			if file.Flags&(64|256) != 0 {
				continue
			}
			relative, err := SafeRelativePath(file.FileName)
			if err != nil {
				return nil, err
			}
			officialByPath[strings.ToLower(relative)] = file
		}
	}
	chunks := make([]model.Chunk, 0)
	chunkIndex := make(map[string]uint32)
	files, totalBytes, err := b.scanInstalledFiles(
		game.InstallPath,
		officialByPath,
		&chunks,
		chunkIndex,
	)
	if err != nil {
		return nil, err
	}
	manifestEntries, manifestBytes, err := b.manifestEntries(loaded, chunkIndex, &chunks)
	if err != nil {
		return nil, err
	}
	files = append(files, manifestEntries...)
	totalBytes += manifestBytes
	warnings := []string{}
	if len(acfBytes) == 0 {
		warnings = append(warnings, "Source app manifest is unavailable.")
	}
	if len(loaded) == 0 {
		warnings = append(warnings, "No local depot manifests were found; only local files are available.")
	}
	if encrypted > 0 {
		warnings = append(warnings, fmt.Sprintf("%d depot manifests could not be decrypted.", encrypted))
	}
	for _, value := range missing {
		warnings = append(warnings, "Missing depot manifest "+value+".")
	}
	plan := &model.Plan{
		AppID:               game.AppID,
		GameName:            game.Name,
		InstallDir:          filepath.Base(filepath.Clean(game.InstallPath)),
		CoverURL:            game.CoverURL,
		SourceAppManifest:   string(acfBytes),
		LuaContent:          luaContent,
		LuaEnabled:          game.LuaEnabled && luaContent != "",
		ManifestAvailable:   len(loaded) > 0 && encrypted == 0,
		TotalCandidateBytes: totalBytes,
		Warnings:            warnings,
		Files:               files,
		Chunks:              chunks,
		CreatedAt:           time.Now().Unix(),
	}
	plan.ID = planID(plan)
	return plan, nil
}

func (b *Builder) scanInstalledFiles(
	root string,
	official map[string]ManifestFile,
	chunks *[]model.Chunk,
	chunkIndex map[string]uint32,
) ([]model.PlanFile, int64, error) {
	var paths []string
	err := filepath.WalkDir(root, func(path string, entry os.DirEntry, err error) error {
		if contextErr := b.context().Err(); contextErr != nil {
			return contextErr
		}
		if err != nil {
			return err
		}
		if entry.Type()&os.ModeSymlink != 0 {
			return fmt.Errorf("linked game content is not supported: %s", path)
		}
		if entry.IsDir() {
			return nil
		}
		paths = append(paths, path)
		return nil
	})
	if err != nil {
		return nil, 0, err
	}
	sort.Slice(paths, func(i, j int) bool { return strings.ToLower(paths[i]) < strings.ToLower(paths[j]) })
	files := make([]model.PlanFile, 0, len(paths))
	seenOfficial := make(map[string]bool, len(official))
	var total int64
	for _, path := range paths {
		if err := b.context().Err(); err != nil {
			return nil, 0, err
		}
		relative, err := filepath.Rel(root, path)
		if err != nil {
			return nil, 0, err
		}
		relative = normalizeRelative(relative)
		manifestFile, officialFile := official[strings.ToLower(relative)]
		info, err := os.Stat(path)
		if err != nil {
			return nil, 0, err
		}
		sourceModified := int64(0)
		category := "official"
		selected := true
		if !officialFile {
			sourceModified = info.ModTime().UnixMilli()
			category = "extra"
			selected = false
		} else {
			seenOfficial[strings.ToLower(relative)] = true
		}
		id := fileID(relative)
		file := model.PlanFile{
			ID: id, RelativePath: relative, Size: info.Size(),
			Category: category, Selected: selected, SourceModified: sourceModified,
			SourcePath: path,
		}
		switch {
		case officialFile:
			file.ExpectedSize = int64(manifestFile.Size)
			if b.AllowMissingOfficial {
				file.SHA1 = hex.EncodeToString(manifestFile.SHA)
				file.Size = int64(manifestFile.Size)
				file.SourceUnverified = false
				if err := appendManifestChunks(&file, manifestFile, chunks, chunkIndex); err != nil {
					return nil, 0, err
				}
			} else if uint64(info.Size()) == manifestFile.Size {
				file.SHA1 = hex.EncodeToString(manifestFile.SHA)
				// Preserve the official manifest as the expected source. The
				// sender validates actual bytes only when a transfer starts.
				file.SourceUnverified = true
				if err := appendManifestChunks(&file, manifestFile, chunks, chunkIndex); err != nil {
					return nil, 0, err
				}
			} else {
				file.Category = "patched"
				file.HashPending = true
				file.PatchReason = "size"
			}
		default:
			// Extra files are surfaced by metadata only. Their bytes are read
			// after the user selects them and the transfer is actually started.
			file.HashPending = true
		}
		files = append(files, file)
		total += file.Size
	}
	if !b.AllowMissingOfficial {
		for relative := range official {
			if !seenOfficial[relative] {
				return nil, 0, fmt.Errorf("official source file is missing: %s", relative)
			}
		}
	}
	return files, total, nil
}

func appendManifestChunks(file *model.PlanFile, manifest ManifestFile, chunks *[]model.Chunk, indexMap map[string]uint32) error {
	ordered := append([]ManifestChunk(nil), manifest.Chunks...)
	sort.Slice(ordered, func(i, j int) bool { return ordered[i].Offset < ordered[j].Offset })
	var end uint64
	for _, chunk := range ordered {
		if chunk.OriginalSize == 0 {
			continue
		}
		if chunk.Offset != end || chunk.OriginalSize > manifest.Size-end ||
			chunk.OriginalSize > uint64(protocol.MaxChunkSize) || len(chunk.SHA) != sha1.Size {
			return fmt.Errorf("invalid depot chunk coverage: %s", file.RelativePath)
		}
		end += chunk.OriginalSize
	}
	if end != manifest.Size {
		return fmt.Errorf("depot chunks do not cover source file: %s", file.RelativePath)
	}
	for _, chunk := range manifest.Chunks {
		if chunk.OriginalSize == 0 {
			continue
		}
		sha := hex.EncodeToString(chunk.SHA)
		// Unverified manifest chunks are scoped to a source file and offset.
		// This avoids treating equal digest blocks from unrelated files as a
		// trusted source before the receiver has checked the actual bytes.
		id := "m-" + sha
		if file.SourceUnverified {
			id = fmt.Sprintf("m-%s-%s-%d", sha, file.ID, chunk.Offset)
		}
		appendSourceChunk(file, chunks, indexMap, int64(chunk.Offset), model.Chunk{
			ID: id, Size: int64(chunk.OriginalSize), SHA1: sha, CRC: chunk.CRC,
		})
	}
	return nil
}

func appendSourceChunk(file *model.PlanFile, chunks *[]model.Chunk, indexMap map[string]uint32, offset int64, chunk model.Chunk) {
	index, exists := indexMap[chunk.ID]
	if !exists {
		index = uint32(len(*chunks))
		indexMap[chunk.ID] = index
		*chunks = append(*chunks, chunk)
	}
	file.Chunks = append(file.Chunks, model.FileChunkRef{ChunkIndex: index, Offset: offset, Size: chunk.Size})
}

func (b *Builder) manifestEntries(
	manifests []*Manifest,
	chunkIndex map[string]uint32,
	chunks *[]model.Chunk,
) ([]model.PlanFile, int64, error) {
	result := make([]model.PlanFile, 0, len(manifests))
	var total int64
	for _, manifest := range manifests {
		path := manifest.SourcePath
		if path == "" {
			continue
		}
		content, err := os.ReadFile(path)
		if err != nil {
			continue
		}
		relative := filepath.ToSlash(filepath.Join("depotcache", filepath.Base(path)))
		id := "manifest-" + manifestFileNameID(manifest.DepotID, manifest.ManifestGID)
		sha1Bytes := sha1.Sum(content)
		sha256Bytes := sha256.Sum256(content)
		file := model.PlanFile{
			ID: id, RelativePath: relative, Size: int64(len(content)),
			SHA1: hex.EncodeToString(sha1Bytes[:]), SHA256: hex.EncodeToString(sha256Bytes[:]),
			Category: "depotManifest", Selected: true, SourcePath: path,
		}
		if err := appendFixedChunks(b.context(), &file, chunks, chunkIndex); err != nil {
			return nil, 0, err
		}
		result = append(result, file)
		total += file.Size
	}
	return result, total, nil
}

func (b *Builder) loadManifests(
	libraryPath string,
	refs map[uint32]string,
) ([]*Manifest, []string, int, error) {
	var manifests []*Manifest
	var missing []string
	encrypted := 0
	for _, depotID := range sortedKeys(refs) {
		manifestID := refs[depotID]
		name := fmt.Sprintf("%d_%s.manifest", depotID, manifestID)
		candidates := []string{
			filepath.Join(libraryPath, "steamapps", "depotcache", name),
			filepath.Join(b.Config.SteamPath, "depotcache", name),
		}
		var content []byte
		var sourcePath string
		var err error
		for _, candidate := range candidates {
			content, err = os.ReadFile(candidate)
			if err == nil {
				sourcePath = candidate
				break
			}
		}
		if err != nil {
			missing = append(missing, strings.TrimSuffix(name, ".manifest"))
			continue
		}
		manifest, err := ParseManifest(content, b.Keys[depotID])
		if err != nil {
			missing = append(missing, strings.TrimSuffix(name, ".manifest"))
			continue
		}
		manifest.SourcePath = sourcePath
		if manifest.FilenamesEncrypted {
			encrypted++
		}
		manifests = append(manifests, manifest)
	}
	return manifests, missing, encrypted, nil
}

func manifestReferences(acf, lua string) (map[uint32]string, error) {
	result := make(map[uint32]string)
	if strings.TrimSpace(acf) != "" {
		root, err := ParseVDF(acf)
		if err != nil {
			return nil, err
		}
		state := MapValue(root, "AppState")
		if state == nil {
			state = root
		}
		for _, key := range []string{"InstalledDepots", "MountedDepots"} {
			depots := MapValue(state, key)
			for idText, value := range depots {
				id, err := strconv.ParseUint(idText, 10, 32)
				if err != nil {
					continue
				}
				manifestID := ""
				if nested, ok := value.(map[string]any); ok {
					manifestID = StringValue(VDF(nested), "manifest")
					if manifestID == "" {
						manifestID = StringValue(VDF(nested), "gid")
					}
				} else {
					manifestID = fmt.Sprint(value)
				}
				if manifestID != "" && manifestID != "<nil>" {
					result[uint32(id)] = manifestID
				}
			}
			// The installed depot set describes the files in this game root.
			// Lua pins can name other versions, platforms or shared runtime
			// depots; those must not replace or extend installed content.
			if len(result) != 0 {
				return result, nil
			}
		}
	}
	for _, match := range manifestReferencePattern.FindAllStringSubmatch(lua, -1) {
		id, err := strconv.ParseUint(match[1], 10, 32)
		if err != nil {
			continue
		}
		result[uint32(id)] = match[2]
	}
	return result, nil
}

func Filter(plan *model.Plan, selectedOptional map[string]bool) *model.Plan {
	files := make([]model.PlanFile, 0, len(plan.Files))
	for _, file := range plan.Files {
		switch file.Category {
		case "official", "patched", "depotManifest":
			file.Selected = true
		case "extra":
			file.Selected = selectedOptional[file.ID]
		default:
			file.Selected = false
		}
		if file.Selected {
			file.Chunks = append([]model.FileChunkRef(nil), file.Chunks...)
			files = append(files, file)
		}
	}
	oldChunks := plan.Chunks
	newChunks := make([]model.Chunk, 0)
	indexMap := make(map[uint32]uint32)
	for fileIndex := range files {
		for refIndex := range files[fileIndex].Chunks {
			old := files[fileIndex].Chunks[refIndex].ChunkIndex
			index, ok := indexMap[old]
			if !ok {
				index = uint32(len(newChunks))
				indexMap[old] = index
				newChunks = append(newChunks, oldChunks[old])
			}
			files[fileIndex].Chunks[refIndex].ChunkIndex = index
		}
	}
	result := *plan
	result.Files = files
	result.Chunks = newChunks
	result.ID = planID(&result)
	return &result
}

func Summary(plan *model.Plan) model.PlanSummary {
	summary := model.PlanSummary{
		ID: plan.ID, AppID: plan.AppID, GameName: plan.GameName,
		InstallDir: plan.InstallDir, CoverURL: plan.CoverURL,
		LuaEnabled: plan.LuaEnabled, ManifestAvailable: plan.ManifestAvailable,
		LuaAvailable: plan.LuaContent != "",
		ChunkCount:   len(plan.Chunks), Warnings: append([]string(nil), plan.Warnings...),
	}
	for _, file := range plan.Files {
		switch file.Category {
		case "official":
			summary.OfficialFiles++
			summary.OfficialBytes += file.Size
			summary.SelectedBytes += file.Size
		case "patched":
			summary.PatchedBytes += file.Size
			summary.PatchedFiles = append(summary.PatchedFiles, model.FileSummary{
				ID: file.ID, RelativePath: file.RelativePath, Size: file.Size,
				Category: file.Category, ExpectedSize: file.ExpectedSize,
				ActualSize: file.Size, Reason: file.PatchReason,
			})
			summary.SelectedBytes += file.Size
		case "depotManifest":
			summary.ManifestFiles++
			summary.ManifestBytes += file.Size
			summary.SelectedBytes += file.Size
		case "extra":
			summary.OptionalBytes += file.Size
			summary.OptionalFiles = append(summary.OptionalFiles, model.FileSummary{
				ID: file.ID, RelativePath: file.RelativePath, Size: file.Size, Category: file.Category,
			})
		}
	}
	return summary
}

// PreparedFile contains the actual bytes metadata for one file. Its chunk
// indices are local to PreparedFile and are remapped by ReplaceFiles.
type PreparedFile struct {
	File   model.PlanFile
	Chunks []model.Chunk
}

// PrepareFile is the only planner operation that reads a game file body. The
// caller invokes it for a selected pending file or after the receiver requests
// a rehash; Build itself never calls it for game content.
func PrepareFile(ctx context.Context, file model.PlanFile) (PreparedFile, error) {
	if file.SourcePath == "" {
		return PreparedFile{}, fmt.Errorf("source file is required")
	}
	if err := ctx.Err(); err != nil {
		return PreparedFile{}, err
	}
	info, err := os.Stat(file.SourcePath)
	if err != nil {
		return PreparedFile{}, err
	}
	expectedSHA := file.SHA1
	wasUnverified := file.SourceUnverified
	file.Size = info.Size()
	file.HashPending = false
	file.SourceUnverified = false
	file.Chunks = nil
	if file.PatchReason == "" && file.Category == "patched" {
		file.PatchReason = "checksum"
	}
	input, err := os.Open(file.SourcePath)
	if err != nil {
		return PreparedFile{}, err
	}
	defer input.Close()
	buffer := make([]byte, minInt64(fixedChunkSize, file.Size))
	whole1 := sha1.New()
	whole256 := sha256.New()
	chunks := make([]model.Chunk, 0, (file.Size+fixedChunkSize-1)/fixedChunkSize)
	for offset := int64(0); offset < file.Size; offset += fixedChunkSize {
		if err := ctx.Err(); err != nil {
			return PreparedFile{}, err
		}
		length := minInt64(fixedChunkSize, file.Size-offset)
		data := buffer[:length]
		if _, err := io.ReadFull(input, data); err != nil {
			return PreparedFile{}, err
		}
		sum := sha1.Sum(data)
		_, _ = whole1.Write(data)
		_, _ = whole256.Write(data)
		sha := hex.EncodeToString(sum[:])
		chunks = append(chunks, model.Chunk{ID: "f-" + sha, Size: length, SHA1: sha})
		file.Chunks = append(file.Chunks, model.FileChunkRef{
			ChunkIndex: uint32(len(chunks) - 1), Offset: offset, Size: length,
		})
	}
	file.SHA1 = hex.EncodeToString(whole1.Sum(nil))
	file.SHA256 = hex.EncodeToString(whole256.Sum(nil))
	if file.Category == "official" && wasUnverified && expectedSHA != "" && file.SHA1 != expectedSHA {
		file.Category = "patched"
		if file.PatchReason == "" {
			file.PatchReason = "checksum"
		}
	}
	return PreparedFile{File: file, Chunks: chunks}, nil
}

// ReplaceFiles clones a plan and replaces the supplied files with their actual
// prepared metadata. Chunks are compacted and deduplicated by their immutable
// IDs; the input plan is never mutated, which keeps multi-device batches safe.
func ReplaceFiles(value *model.Plan, prepared []PreparedFile) *model.Plan {
	if value == nil {
		return nil
	}
	preparedByID := make(map[string]PreparedFile, len(prepared))
	for _, item := range prepared {
		preparedByID[item.File.ID] = item
	}
	result := *value
	result.Files = make([]model.PlanFile, 0, len(value.Files))
	result.Chunks = make([]model.Chunk, 0, len(value.Chunks))
	chunkIndex := make(map[string]uint32, len(value.Chunks))
	for _, original := range value.Files {
		file := original
		sourceChunks := value.Chunks
		if item, ok := preparedByID[file.ID]; ok {
			file = item.File
			sourceChunks = item.Chunks
		}
		file.Chunks = append([]model.FileChunkRef(nil), file.Chunks...)
		for refIndex := range file.Chunks {
			oldIndex := file.Chunks[refIndex].ChunkIndex
			chunk := sourceChunks[oldIndex]
			index, exists := chunkIndex[chunk.ID]
			if !exists {
				index = uint32(len(result.Chunks))
				chunkIndex[chunk.ID] = index
				result.Chunks = append(result.Chunks, chunk)
			}
			file.Chunks[refIndex].ChunkIndex = index
		}
		result.Files = append(result.Files, file)
	}
	result.ID = planID(&result)
	return &result
}

func appendFixedChunks(ctx context.Context, file *model.PlanFile, chunks *[]model.Chunk, indexMap map[string]uint32) error {
	if file.Size <= 0 {
		empty := sha1.Sum(nil)
		file.SHA1 = hex.EncodeToString(empty[:])
		return nil
	}
	source, err := os.Open(file.SourcePath)
	if err != nil {
		return err
	}
	defer source.Close()
	buffer := make([]byte, minInt64(fixedChunkSize, file.Size))
	whole := sha1.New()
	for offset := int64(0); offset < file.Size; offset += fixedChunkSize {
		if err := ctx.Err(); err != nil {
			return err
		}
		length := minInt64(fixedChunkSize, file.Size-offset)
		data := buffer[:length]
		if _, err := io.ReadFull(source, data); err != nil {
			return fmt.Errorf("read source file %s: %w", file.RelativePath, err)
		}
		sum := sha1.Sum(data)
		_, _ = whole.Write(data)
		sha := hex.EncodeToString(sum[:])
		id := "f-" + sha
		appendSourceChunk(file, chunks, indexMap, offset, model.Chunk{ID: id, Size: length, SHA1: sha})
	}
	if file.SHA1 == "" {
		file.SHA1 = hex.EncodeToString(whole.Sum(nil))
	}
	return nil
}

func (b *Builder) context() context.Context {
	if b.Context == nil {
		return context.Background()
	}
	return b.Context
}

func planID(plan *model.Plan) string {
	type idFile struct {
		ID           string               `json:"id"`
		RelativePath string               `json:"relativePath"`
		Size         int64                `json:"size"`
		SHA1         string               `json:"sha1"`
		SHA256       string               `json:"sha256"`
		Category     string               `json:"category"`
		Selected     bool                 `json:"selected"`
		Modified     int64                `json:"modified"`
		HashPending  bool                 `json:"hashPending"`
		Unverified   bool                 `json:"unverified"`
		ExpectedSize int64                `json:"expectedSize"`
		PatchReason  string               `json:"patchReason"`
		Chunks       []model.FileChunkRef `json:"chunks"`
	}
	files := make([]idFile, 0, len(plan.Files))
	for _, file := range plan.Files {
		if !file.Selected {
			continue
		}
		files = append(files, idFile{
			ID: file.ID, RelativePath: file.RelativePath, Size: file.Size,
			SHA1: file.SHA1, SHA256: file.SHA256, Category: file.Category,
			Selected: file.Selected, Modified: file.SourceModified,
			HashPending: file.HashPending, Unverified: file.SourceUnverified,
			ExpectedSize: file.ExpectedSize, PatchReason: file.PatchReason,
			Chunks: file.Chunks,
		})
	}
	value := struct {
		AppID      uint32        `json:"appId"`
		ACF        string        `json:"acf"`
		Lua        string        `json:"lua"`
		LuaEnabled bool          `json:"luaEnabled"`
		Files      []idFile      `json:"files"`
		Chunks     []model.Chunk `json:"chunks"`
	}{plan.AppID, plan.SourceAppManifest, plan.LuaContent, plan.LuaEnabled, files, plan.Chunks}
	data, _ := json.Marshal(value)
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}

func fileID(path string) string {
	sum := sha256.Sum256([]byte(path))
	return hex.EncodeToString(sum[:])[:24]
}

func manifestFileNameID(depot uint32, manifest uint64) string {
	sum := sha256.Sum256([]byte(fmt.Sprintf("%d_%d", depot, manifest)))
	return hex.EncodeToString(sum[:])[:16]
}

func normalizeRelative(value string) string {
	value = strings.ReplaceAll(value, `\`, "/")
	value = strings.TrimLeft(value, "/")
	return filepath.ToSlash(filepath.Clean(value))
}

func sortedKeys(values map[uint32]string) []uint32 {
	keys := make([]uint32, 0, len(values))
	for key := range values {
		keys = append(keys, key)
	}
	sort.Slice(keys, func(i, j int) bool { return keys[i] < keys[j] })
	return keys
}

func minInt64(a, b int64) int64 {
	if a < b {
		return a
	}
	return b
}

func HashFile(path string) (string, string, error) {
	file, err := os.Open(path)
	if err != nil {
		return "", "", err
	}
	defer file.Close()
	h1 := sha1.New()
	h256 := sha256.New()
	if _, err := io.Copy(io.MultiWriter(h1, h256), file); err != nil {
		return "", "", err
	}
	return hex.EncodeToString(h1.Sum(nil)), hex.EncodeToString(h256.Sum(nil)), nil
}
