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
	Added     int `json:"added"`
	Updated   int `json:"updated"`
	Skipped   int `json:"skipped"`
	Total     int `json:"total"`
	MarkedOff int `json:"marked_offline"` // 源离线时标记为不可用的条目数
}

// ScanSource 增量扫描：新增或 mtime/size 变化才更新
func (s *Scanner) ScanSource(ctx context.Context, src model.MediaSource) (ScanResult, error) {
	var res ScanResult
	srcImpl, err := source.New(src.Kind, src.Config, s.cfg.Scan.VideoExts)
	if err != nil {
		return res, err
	}
	if c, ok := srcImpl.(interface{ Close() error }); ok {
		defer c.Close() // 释放 SMB 等有状态连接
	}
	// 扫描起点：local 用 root，远程源用根目录 "/"
	scanRoot := source.ConfigString(src.Config, "root")
	if scanRoot == "" {
		scanRoot = source.ConfigString(src.Config, "path")
	}
	if scanRoot == "" {
		scanRoot = "/"
	}
	entries, err := srcImpl.List(ctx, scanRoot)
	if err != nil {
		// 远程源离线：标记该源所有条目为不可用，不删除记录
		if src.Kind != "local" {
			r := s.db.Model(&model.Item{}).Where("source_id = ? AND available = ?", src.ID, true).
				Update("available", false)
			if r.Error == nil {
				res.MarkedOff = int(r.RowsAffected)
			}
			return res, nil
		}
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
	matched := make(map[uuid.UUID]bool, len(existing))

	showIDs := map[string]uuid.UUID{}
	// 复用已存在剧集的 show_id：新增剧集文件（下次扫描才出现）必须归入同一部剧，
	// 否则每次扫描新建 show_id 会把同一部剧拆成多个条目。
	// key 用文件名重新解析出的剧名，避免刮削改写 title 后与解析结果不一致。
	for _, it := range existing {
		if it.ShowID != nil {
			key := strings.ToLower(ParseFilename(it.Path).Title)
			if _, ok := showIDs[key]; !ok {
				showIDs[key] = *it.ShowID
			}
		}
	}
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
			matched[old.ID] = true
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

	// 本次列表未命中的旧条目（文件已删除/改名）标记为不可用，不删除记录
	var missingIDs []uuid.UUID
	for _, it := range existing {
		if !matched[it.ID] && it.Available {
			missingIDs = append(missingIDs, it.ID)
		}
	}
	for start := 0; start < len(missingIDs); start += batchSize {
		end := start + batchSize
		if end > len(missingIDs) {
			end = len(missingIDs)
		}
		r := s.db.Model(&model.Item{}).Where("id IN ?", missingIDs[start:end]).Update("available", false)
		if r.Error == nil {
			res.MarkedOff += int(r.RowsAffected)
		}
	}

	now := time.Now()
	if err := s.db.Model(&model.MediaSource{}).Where("id = ?", src.ID).Update("last_scan_at", now).Error; err != nil {
		log.Printf("update last_scan_at: %v", err)
	}
	return res, nil
}
