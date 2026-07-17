import { Request, Response, NextFunction } from 'express';
/**
 * Centralized Express error handler.
 * All error responses include { error: "..." } to match the frontend's parseApiError().
 */
export declare function errorHandler(err: Error, _req: Request, res: Response, _next: NextFunction): void;
//# sourceMappingURL=errorHandler.d.ts.map