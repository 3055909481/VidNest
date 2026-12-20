package search

import (
	"context"
	"log/slog"

	"github.com/3055909481/VidNest/server/internal/model"
	"gorm.io/gorm"
)

// Indexer 索引同步服务
type Indexer struct {
	db      *gorm.DB
	client  *Client
	log     *slog.Logger
	enabled bool
}

func NewIndexer(db *gorm.DB, client *Client, log *slog.Logger, enabled bool) *Indexer {
	return &Indexer{db: db, client: client, log: log, enabled: enabled}
}

func (i *Indexer) Enabled() bool { return i.enabled }

// Search 转发搜索到 Meilisearch
func (i *Indexer) Search(ctx context.Context, q string, limit int) ([]Hit, error) {
	return i.client.Search(ctx, q, limit)
}

// EnsureIndex 初始化索引
func (i *Indexer) EnsureIndex(ctx context.Context) error {
	if !i.enabled {
		return nil
	}
	return i.client.EnsureIndex(ctx)
}

// Rebuild 全量重建索引
func (i *Indexer) Rebuild(ctx context.Context) (int, error) {
	if !i.enabled {
		return 0, nil
	}
	var items []model.Item
	if err := i.db.Find(&items).Error; err != nil {
		return 0, err
	}
	// 先清空再写入：只 AddDocuments 会让已删除条目的旧文档永久残留
	if err := i.client.DeleteAllDocuments(ctx); err != nil {
		return 0, err
	}
	docs := make([]IndexDoc, 0, len(items))
	for _, it := range items {
		docs = append(docs, itemToDoc(it))
	}
	// 分批写入
	batch := 500
	for start := 0; start < len(docs); start += batch {
		end := start + batch
		if end > len(docs) {
			end = len(docs)
		}
		if err := i.client.AddDocuments(ctx, docs[start:end]); err != nil {
			return start, err
		}
	}
	i.log.Info("search index rebuilt", "docs", len(docs))
	return len(docs), nil
}

// UpsertItem 单条更新
func (i *Indexer) UpsertItem(ctx context.Context, item model.Item) {
	if !i.enabled {
		return
	}
	if err := i.client.AddDocuments(ctx, []IndexDoc{itemToDoc(item)}); err != nil {
		i.log.Warn("index upsert failed", "id", item.ID, "err", err)
	}
}

// RemoveItem 单条删除
func (i *Indexer) RemoveItem(ctx context.Context, id string) {
	if !i.enabled {
		return
	}
	if err := i.client.DeleteDocument(ctx, id); err != nil {
		i.log.Warn("index delete failed", "id", id, "err", err)
	}
}

// RemoveBySource 删除来源的所有文档
func (i *Indexer) RemoveBySource(ctx context.Context, sourceID string) {
	if !i.enabled {
		return
	}
	if err := i.client.DeleteDocumentsBySource(ctx, sourceID); err != nil {
		i.log.Warn("index delete by source failed", "source", sourceID, "err", err)
	}
}

func itemToDoc(it model.Item) IndexDoc {
	year := 0
	if it.Year != nil {
		year = *it.Year
	}
	overview, _ := it.Metadata["overview"].(string)
	genres := ""
	if g, ok := it.Metadata["genres"]; ok {
		genres = toString(g)
	}
	return IndexDoc{
		ID: it.ID.String(), SourceID: it.SourceID.String(),
		Title: it.Title, OrigTitle: it.OriginalTitle, Path: it.Path,
		Kind: it.Kind, Year: year, Overview: overview, Genres: genres,
	}
}

func toString(v any) string {
	switch x := v.(type) {
	case string:
		return x
	case []any:
		out := ""
		for _, e := range x {
			if s, ok := e.(string); ok {
				if out != "" {
					out += " "
				}
				out += s
			}
		}
		return out
	default:
		return ""
	}
}
