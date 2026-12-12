import os
from flask import Flask, jsonify
from config import Config
from extensions import db, migrate, jwt


def create_app(config_class=Config):
    """Фабрика приложения (Application Factory pattern)."""
    
    frontend_dir = os.path.abspath(
        os.path.join(os.path.dirname(__file__), "..", "frontend")
    )
    app = Flask(
        __name__,
        static_folder=frontend_dir,
        static_url_path=""
    )
    app.config.from_object(config_class)

    app.json.ensure_ascii = False
    
    # Инициализация расширений
    db.init_app(app)
    migrate.init_app(app, db)
    jwt.init_app(app)

    # CORS - разрешаем запросы от frontend
    from flask_cors import CORS
    CORS(app, resources={r"/api/*": {"origins": "*"}})
    
    # Импорт моделей - ВАЖНО до миграций!
    from models import user, mountain, group, ascent  # noqa: F401
    
    # Регистрация blueprints (маршрутов)
    from routes.auth import auth_bp
    app.register_blueprint(auth_bp, url_prefix='/api/auth')
    from routes.groups import groups_bp
    app.register_blueprint(groups_bp, url_prefix='/api/groups')
    from routes.mountains import mountains_bp
    app.register_blueprint(mountains_bp, url_prefix='/api/mountains')
    from routes.ascents import ascents_bp
    app.register_blueprint(ascents_bp, url_prefix='/api/ascents')
    from routes.users import users_bp
    app.register_blueprint(users_bp, url_prefix='/api/users')
    from routes.reports import reports_bp
    app.register_blueprint(reports_bp, url_prefix='/api/reports')
    
    # Health-check (пункт 6 задания)
    @app.route('/health')
    def health():
        try:
            db.session.execute(db.text('SELECT 1'))
            if os.getenv("ALPTRACK_RELEASE"):
                db.session.execute(db.text('SELECT 1 FROM nonexistent_health_table'))
                
            return jsonify({
                "status": "ok",
                "database": "connected"
            }), 200
        except Exception:
            return jsonify({
                "status": "error",
                "database": "disconnected"
            }), 500
    
    # ЛР6: версия именно запущенного образа
    @app.route('/version')
    def version():
        return jsonify({"app": "AlpTrack", "version": os.getenv("ALPTRACK_RELEASE", "dev")}), 200

    # Глобальные обработчики ошибок (защита от утечки стек-трейсов)
    @app.errorhandler(404)
    def not_found(error):
        return jsonify({"error": "Ресурс не найден"}), 404
    
    @app.errorhandler(500)
    def internal_error(error):
        return jsonify({"error": "Внутренняя ошибка сервера"}), 500
    
    @app.route("/")
    def index():
        return app.send_static_file("index.html")

    return app


if __name__ == '__main__':
    app = create_app()
    app.run(debug=False, port=5000)