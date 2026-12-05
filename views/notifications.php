<?php // Notifications. Variables: $notifications ?>
<div class="page-head">
  <div>
    <h1>Notifications</h1>
    <p class="subtitle">E-mails about your capsules. On AWS they are delivered through Amazon SES.</p>
  </div>
</div>

<?php if ($notifications): ?>
<div class="card table-card">
  <table>
    <thead>
      <tr><th scope="col">Date</th><th scope="col">To</th><th scope="col">Message</th><th scope="col">E-mail</th></tr>
    </thead>
    <tbody>
<?php foreach ($notifications as $notification): ?>
      <tr>
        <td class="nowrap"><?= time_tag($notification['created_at']) ?></td>
        <td><?= e($notification['recipient']) ?></td>
        <td><?= e($notification['message']) ?></td>
        <td class="nowrap"><?= !empty($notification['email_sent_at']) ? 'Sent ' . time_tag($notification['email_sent_at']) : 'Not sent' ?></td>
      </tr>
<?php endforeach; ?>
    </tbody>
  </table>
</div>
<?php else: ?>
<div class="card empty">
  <?= icon('bell') ?>
  <h2>No notifications yet</h2>
  <p>They appear when you create a capsule and when it opens.</p>
</div>
<?php endif; ?>
