<?xml version="1.0" encoding="UTF-8"?>
<!-- 由 Jenkins 任务 S2 阶段渲染：mirror 指向 Nexus maven-public，server id=nexus 提供发布凭据 -->
<settings xmlns="http://maven.apache.org/SETTINGS/1.0.0">
  <mirrors>
    <mirror>
      <id>nexus-public</id>
      <mirrorOf>central</mirrorOf>
      <name>Nexus maven-public</name>
      <url>http://192.168.100.103:8081/repository/maven-public</url>
    </mirror>
  </mirrors>
  <servers>
    <server>
      <id>nexus</id>
      <username>admin</username>
      <password>admin123</password>
    </server>
  </servers>
</settings>
