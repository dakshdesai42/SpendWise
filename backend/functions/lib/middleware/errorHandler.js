"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.errorHandler = errorHandler;
/**
 * Centralized Express error handler.
 * All error responses include { error: "..." } to match the frontend's parseApiError().
 */
function errorHandler(err, _req, res, _next) {
    console.error('Unhandled error:', err);
    // Plaid errors have a response.data.error_message
    const plaidError = err.response;
    if (plaidError?.data?.error_message) {
        res.status(502).json({
            error: plaidError.data.error_message,
            code: plaidError.data.error_code,
        });
        return;
    }
    res.status(500).json({
        error: err.message || 'Internal server error',
    });
}
//# sourceMappingURL=errorHandler.js.map