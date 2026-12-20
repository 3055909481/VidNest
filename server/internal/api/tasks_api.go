package api

import (
	"net/http"

	"github.com/gin-gonic/gin"
)

// listTasks GET /api/tasks（admin）：后台任务状态
func (s *Server) listTasks(c *gin.Context) {
	items := make([]any, 0)
	if s.scheduler != nil {
		for _, st := range s.scheduler.Snapshot() {
			items = append(items, st)
		}
	}
	c.JSON(http.StatusOK, gin.H{"items": items, "total": len(items)})
}

// runTask POST /api/tasks/:name/run（admin）：手动异步触发任务
func (s *Server) runTask(c *gin.Context) {
	name := c.Param("name")
	if s.scheduler == nil || !s.scheduler.Trigger(c.Request.Context(), name) {
		c.JSON(http.StatusNotFound, gin.H{"error": "task not found"})
		return
	}
	c.JSON(http.StatusAccepted, gin.H{"accepted": true, "task": name})
}
