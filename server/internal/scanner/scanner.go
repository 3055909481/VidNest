package scanner

import (
	"context"
	"log"
	"strings"
	"time"

	"github.com/google/uuid"
	"github.com/3055909481/VidNest/server/internal/config"
	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/3055909481/VidNest/server/internal/source"
	"gorm.io/gorm"
)

// Scanner 扫描媒体源并入库
type Scanner struct {
	db  *gorm.DB
	cfg *config.Config
}

func New(db *gorm.DB, cfg *config.Config) *Scanner {
	return &Scanner{db: db, cfg: cfg}
}

// ScanResult 扫描结果
type ScanResult struct {
	Added   int `json:"added"`
	Updated int `json:"updated"`
	Skipped int `json:"skipped"`
	Total   int `json:"total"`
}

// ScanSource 增量扫描：新增或 mtime/size 变化才更新
func (s *Scanner) ScanSource(ctx context.Context, src model.MediaSource) (ScanResult, error) {
	var res ScanResult
	root, _ := src.Config["root"].(string)
	if root == "" {
		return res, context.Canceled
	}
	srcImpl := source.NewLocal(root, s.cfg.Scan.VideoExts)
	entries, err := srcImpl.List(ctx, root)
	if err != nil {
		return res, err
	}
	res.Total = len(entries)

	var existing []model.Item
	if err := s.db.Where("source_id = ?", src.ID).Find(&existing).Error; err != nil {
		return res, err
	}
	seen := make(map[string]model.Item, len(existing))
	pathKey := func(p string) string { return strings.ToLower(strings.TrimSpace(p)) }
	for _, it := range existing {
		seen[pathKey(it.Path)] = it
	}

	showIDs := map[string]uuid.UUID{}
	batchSize := 200
	batch := make([]model.Item, 0, batchSize)
	flush := func() error {
		if len(batch) == 0 {
			return nil
		}
		if err := s.db.CreateInBatches(batch, batchSize).Error; err != nil {
			return err
		}
		res.Added += len(batch)
		batch = batch[:0]
		return nil
	}

	for _, e := range entries {
		select {
		case <-ctx.Done():
			return res, ctx.Err()
		default:
		}
		key := pathKey(e.Path)
		p := ParseFilename(e.Path)
		if old, ok := seen[key]; ok {
			if old.Size == e.Size && old.Mtime == e.Mtime && old.Available {
				res.Skipped++
				continue
			}
			updates := map[string]any{
				"size": e.Size, "mtime": e.Mtime, "available": true,
				"title": p.Title, "kind": p.Kind,
			}
			if p.Year != nil {
				updates["year"] = *p.Year
			}
			if p.Season != nil {
				updates["season"] = *p.Season
			} else {
				updates["season"] = nil
			}
			if p.Episode != nil {
				updates["episode"] = *p.Episode
			} else {
				updates["episode"] = nil
			}
			if err := s.db.Model(&model.Item{}).Where("id = ?", old.ID).Updates(updates).Error; err != nil {
				log.Printf("update item %s: %v", e.Path, err)
				res.Skipped++
				continue
			}
			res.Updated++
			continue
		}

		item := model.Item{
			SourceID: src.ID, Kind: p.Kind, Path: e.Path,
			Size: e.Size, Mtime: e.Mtime, Available: true,
			Title: p.Title, Metadata: model.JSONMap{"original_path": e.Path},
		}
		if p.Year != nil {
			item.Year = p.Year
		}
		if p.Kind == "episode" {
			showKey := strings.ToLower(p.Title)
			sid, ok := showIDs[showKey]
			if !ok {
				sid = uuid.New()
				showIDs[showKey] = sid
			}
			item.ShowID = &sid
			item.Season = p.Season
			item.Episode = p.Episode
		}
		batch = append(batch, item)
		if len(batch) >= batchSize {
			if err := flush(); err != nil {
				return res, err
			}
		}
	}
	if err := flush(); err != nil {
		return res, err
	}

	now := time.Now()
	if err := s.db.Model(&model.MediaSource{}).Where("id = ?", src.ID).Update("last_scan_at", now).Error; err != nil {
		log.Printf("update last_scan_at: %v", err)
	}
	return res, nil
}
